require "./component_guest"
require "./preview1/guest"

private alias WASI = Awsm::WASI
private alias Sockets = Awsm::WASI::Sockets

# Counts the bytes that a guest is given and the time it takes.
private def module_with_memory(pages : Int32, body : String, limits = Awsm::Runtime::ExecutionLimits.default) : Awsm::Runtime::ModuleInstance
  config = WASI::Config.new
  config.preopen("/", vfs: VFS.memory)
  linker = Awsm::Runtime::Linker.new
  WASI::Preview1.link(linker, WASI::Preview1::Context.new(config))
  mod = Awsm::Text::Parser.parse(<<-WAT)
    (module
      (import "wasi_snapshot_preview1" "fd_prestat_get" (func $prestat (param i32 i32) (result i32)))
      (import "wasi_snapshot_preview1" "random_get" (func $random (param i32 i32) (result i32)))
      (memory (export "memory") #{pages})
      (func (export "run") (result i32) #{body}))
    WAT
  Awsm::Runtime::ModuleInstance.new(Awsm::Runtime::Store.new, mod, linker, limits)
end

describe "guests that ask for too much" do
  it "refuses host names that could not be encoded in reasonable time" do
    config = WASI::Config.new
    config.tcp = VSock::TCP.memory
    name = String.build { |text| 100_000.times { |index| text << (0x4e00 + index % 20_000).chr } }
    host = WASI::Host.new(config)
    failure = expect_raises(WASI::SystemError, "not a host name") { WASI::Bindings::SocketInterfaces.resolve(host, name) }
    failure.code.should eq WASI::ErrorCode::Invalid
  end

  it "refuses a result at the very end of the largest memory" do
    instance = module_with_memory(65_536, "(call $prestat (i32.const 3) (i32.const -4))")
    instance.call("run").should eq [Awsm::Value.i32(WASI::Preview1::Errno::Fault.value.to_i32)]
  end

  it "counts bytes moved for the guest as instructions" do
    limits = Awsm::Runtime::ExecutionLimits.new(max_instructions: 10_000_u64)
    module_with_memory(32, "(call $random (i32.const 0) (i32.const 1000))", limits).call("run").should eq [Awsm::Value.i32(0)]
    expect_raises(Awsm::Runtime::GasExhausted) do
      module_with_memory(32, "(call $random (i32.const 0) (i32.const 2000000))", limits).call("run")
    end
  end

  it "reports connections that a filter denies as errors of WASI" do
    network = VSock::TCP::Network.new(VSock::TCP::Providers::Filtering.new(VSock::TCP::Providers::Memory.new, &.block_private_networks!))
    socket = Sockets::TCPSocket.new(network, Socket::Family::INET)
    failure = expect_raises(WASI::SystemError) { socket.connect(Socket::IPAddress.new("127.0.0.1", 9)) }
    failure.code.should eq WASI::ErrorCode::Access
  end

  it "bounds the memory of directory listings" do
    filesystem = VFS.memory
    100.times { |index| filesystem.file.write("/#{index}", "") }
    config = WASI::Config.new
    config.max_listing_memory = 10_000_u64
    config.preopen("/", vfs: filesystem)

    guest = Preview1Guest.new(config)
    rights = Preview1Guest::Rights::DIRECTORY
    first, second = guest.open(".", rights: rights).as(UInt32), guest.open(".", rights: rights).as(UInt32)
    read = ->(fd : UInt32, cookie : Int32) { guest.call("fd_readdir", fd, 0x1000, 1000, cookie, 0) }
    2.times { read.call(first, 0).success?.should be_true }
    read.call(second, 0).should eq Preview1Guest::Errno::NoMemory
    read.call(first, 5).success?.should be_true
    guest.call("fd_close", first)
    read.call(second, 0).success?.should be_true

    ComponentGuest.run(2, config) do |component|
      root = component.directories[0]
      stream = component.file("read-directory", root)
      component.file("read-directory", root).should eq ComponentGuest.failure("insufficient-memory")
      component.store.drop(stream.as(Awsm::Component::Resource))
      component.file("read-directory", root).should be_a(Awsm::Component::Resource)
    end
  end

  it "bounds how many closed connections still send" do
    server = TCPServer.new("127.0.0.1", 0)
    # Nobody reads, so that no connection ever gets rid of its data.
    peers = Array(TCPSocket).new
    allowance = WASI::Allowance.new(1)
    full = Array.new(2) do
      socket = Sockets::TCPSocket.new(VSock::TCP.system, Socket::Family::INET, leftovers: allowance)
      socket.connect(server.local_address)
      peers << server.accept
      output = socket.output
      loop do
        select
        when timeout(1.second)
          break
        when output_ready(output).receive
          output.write(Bytes.new(output.room.to_i))
        end
      end
      socket
    end
    full.each(&.close)
    # The first one still tries while the second one gave up.
    peers[1].read_timeout = 3.seconds
    expect_ended(peers[1])
    allowance.take?.should be_false
  ensure
    peers.try(&.each(&.close))
    server.try(&.close)
  end
end

private def output_ready(output : WASI::Streams::Output) : Channel(Nil)
  Channel(Nil).new(1).tap do |ready|
    spawn do
      output.block
      ready.send(nil)
    end
  end
end

# Reads what arrives until the connection ends.
private def expect_ended(socket : TCPSocket) : Nil
  buffer = Bytes.new(65_536)
  while socket.read(buffer) > 0
  end
rescue ex : IO::TimeoutError
  fail "the connection is still open"
rescue IO::Error
  # It was reset.
end
