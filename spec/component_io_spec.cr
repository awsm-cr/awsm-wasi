require "spec"
require "./component_guest"

private alias V = Awsm::Component::V
private alias Component = Awsm::Component

private def resource(value : Component::Value?) : Component::Resource
  value.as(Component::Resource)
end

private def pair(value : Component::Value?) : {Component::StreamReader, Component::FutureReader}
  items = value.as(Component::Values::Tuple).items
  {items[0].as(Component::StreamReader), items[1].as(Component::FutureReader)}
end

private def read_all(reader : Component::StreamReader) : String
  String.build { |io| reader.copy_to(io) }
end

# An output whose other side is gone.
private class BrokenPipe < IO
  def read(slice : Bytes) : Int32
    0
  end

  def write(slice : Bytes) : Nil
    raise IO::Error.from_os_error("write", Errno::EPIPE)
  end
end

# A guest whose stdin never has anything.
private def with_silent_input(version : Int32, & : ComponentGuest ->) : Nil
  reader, writer = IO.pipe
  config = Awsm::WASI::Config.new
  config.stdin = reader
  ComponentGuest.run(version, config) { |guest| yield guest }
ensure
  writer.try(&.close)
  reader.try(&.close)
end

describe "WASI 0.2 streams" do
  it "read stdin to its end" do
    config = Awsm::WASI::Config.new
    config.stdin = IO::Memory.new("hello")
    ComponentGuest.run(2, config) do |guest|
      input = resource(guest.call("stdin#get-stdin"))
      guest.try("streams#[method]input-stream.blocking-read", input.borrow, 2_u64).should eq "he".to_slice
      guest.try("streams#[method]input-stream.blocking-skip", input.borrow, 1_u64).should eq 1_u64
      guest.try("streams#[method]input-stream.blocking-read", input.borrow, 9_u64).should eq "lo".to_slice
      2.times { guest.try("streams#[method]input-stream.blocking-read", input.borrow, 9_u64).should eq ComponentGuest.failure("closed") }
    end
  end

  it "write what they permitted, and nothing beyond" do
    config = Awsm::WASI::Config.new
    config.stdout = output = IO::Memory.new
    ComponentGuest.run(2, config) do |guest|
      stream = resource(guest.call("stdout#get-stdout"))
      room = guest.try("streams#[method]output-stream.check-write", stream.borrow).as(UInt64)
      room.should be > 0
      guest.try("streams#[method]output-stream.write", stream.borrow, "one ".to_slice).should be_nil
      guest.try("streams#[method]output-stream.blocking-write-and-flush", stream.borrow, "two".to_slice).should be_nil
      output.to_s.should eq "one two"
      expect_raises(Awsm::Error::Trap, "exceeds what `check-write` permitted") do
        guest.try("streams#[method]output-stream.write", stream.borrow, "x".to_slice)
      end
    end
  end

  it "are closed once the other side is gone" do
    config = Awsm::WASI::Config.new
    config.stdout = BrokenPipe.new
    ComponentGuest.run(2, config) do |guest|
      stream = resource(guest.call("stdout#get-stdout"))
      guest.try("streams#[method]output-stream.blocking-write-and-flush", stream.borrow, "x".to_slice).should eq ComponentGuest.failure("closed")
      guest.try("streams#[method]output-stream.check-write", stream.borrow).should eq ComponentGuest.failure("closed")
    end
  end

  it "copy files" do
    config = Awsm::WASI::Config.new
    vfs = VFS.memory
    config.preopen("/", vfs: vfs)
    ComponentGuest.run(2, config) do |guest|
      root = guest.directories.first
      source = resource(guest.open(root, "a", "create", access: {"read", "write"}))
      stream = resource(guest.file("write-via-stream", source, 0_u64))
      guest.try("streams#[method]output-stream.blocking-write-and-flush", stream.borrow, "content".to_slice).should be_nil
      input = resource(guest.file("read-via-stream", source, 3_u64))
      target = resource(guest.file("write-via-stream", guest.open(root, "b", "create", access: {"write"}).not_nil!, 0_u64))
      guest.try("streams#[method]output-stream.blocking-splice", target.borrow, input.borrow, 99_u64).should eq 4_u64
      guest.try("streams#[method]output-stream.blocking-write-and-flush", target.borrow, Bytes.empty).should be_nil
      copy = resource(guest.file("read-via-stream", guest.open(root, "b").not_nil!, 0_u64))
      guest.try("streams#[method]input-stream.blocking-read", copy.borrow, 99_u64).should eq "tent".to_slice
    end
  end
end

describe Awsm::WASI::Preview2 do
  it "makes streams that a host can pass to a guest" do
    ComponentGuest.run(2) do |guest|
      output = IO::Memory.new
      stream = Awsm::WASI::Preview2.output_stream(guest.host, output)
      guest.try("streams#[method]output-stream.blocking-write-and-flush", stream.borrow, "out".to_slice).should be_nil
      output.to_s.should eq "out"
      stream = Awsm::WASI::Preview2.input_stream(guest.host, IO::Memory.new("in"))
      guest.try("streams#[method]input-stream.blocking-read", stream.borrow, 9_u64).should eq "in".to_slice
    end
  end
end

describe "wasi:io/poll" do
  it "tells what is ready" do
    with_silent_input(2) do |guest|
      input = resource(guest.call("stdin#get-stdin"))
      silent = resource(guest.call("streams#[method]input-stream.subscribe", input.borrow))
      soon = resource(guest.call("clock#subscribe-duration", 1_000_000_u64))
      guest.call("poll#[method]pollable.ready", silent.borrow).should be_false
      guest.call("poll#poll", V.list([silent.borrow, soon.borrow])).should eq V.list([1_u32])
      guest.call("poll#[method]pollable.block", soon.borrow).should be_nil
      expect_raises(Awsm::Error::Trap) { guest.call("poll#poll", V.list([] of Component::Resource)) }
    end
  end

  it "keeps a stream from being dropped before its pollables" do
    with_silent_input(2) do |guest|
      input = resource(guest.call("stdin#get-stdin"))
      pollable = resource(guest.call("streams#[method]input-stream.subscribe", input.borrow))
      expect_raises(Awsm::Error::Trap, "still in use by a pollable") { guest.store.drop(input) }
      guest.store.drop(pollable)
    end
  end

  it "ends when the host stops the guest" do
    with_silent_input(2) do |guest|
      input = resource(guest.call("stdin#get-stdin"))
      never = resource(guest.call("clock#subscribe-duration", UInt64::MAX))
      spawn do
        sleep 5.milliseconds
        guest.host.stop
      end
      expect_raises(Component::LockedDown) { guest.call("poll#[method]pollable.block", never.borrow) }
      expect_raises(Component::LockedDown) { guest.call("poll#poll", V.list([never.borrow])) }
      expect_raises(Component::LockedDown) { guest.try("streams#[method]input-stream.blocking-read", input.borrow, 1_u64) }
    end
  end
end

describe "WASI 0.3 streams" do
  it "carry stdin and stdout, and tell how it went" do
    config = Awsm::WASI::Config.new
    config.stdin = IO::Memory.new("hello")
    config.stdout = output = IO::Memory.new
    ComponentGuest.run(3, config) do |guest|
      input, outcome = pair(guest.call("stdin#read-via-stream"))
      read_all(input).should eq "hello"
      outcome.read.should eq V.ok
      writer, reader = guest.store.stream(Component::Types::U8)
      done = guest.call("stdout#write-via-stream", reader).as(Component::FutureReader)
      writer.write("written".to_slice).should be_true
      writer.close
      done.read.should eq V.ok
      output.to_s.should eq "written"
    end
  end

  it "report a failure and stop taking data" do
    config = Awsm::WASI::Config.new
    config.stdout = BrokenPipe.new
    ComponentGuest.run(3, config) do |guest|
      writer, reader = guest.store.stream(Component::Types::U8)
      done = guest.call("stdout#write-via-stream", reader).as(Component::FutureReader)
      writer.write("x".to_slice)
      done.read.should eq V.error(V.enum("pipe"))
      writer.write("y".to_slice).should be_false
    end
  end

  it "read and write files and list directories" do
    config = Awsm::WASI::Config.new
    config.preopen("/", vfs: VFS.memory)
    ComponentGuest.run(3, config) do |guest|
      root = guest.directories.first
      file = resource(guest.open(root, "a", "create", access: {"read", "write"}))
      writer, reader = guest.store.stream(Component::Types::U8)
      done = guest.call("filesystem#[method]descriptor.write-via-stream", file.borrow, reader, 2_u64).as(Component::FutureReader)
      writer.write("xyz".to_slice)
      writer.close
      done.read.should eq V.ok
      content, outcome = pair(guest.call("filesystem#[method]descriptor.read-via-stream", file.borrow, 1_u64))
      read_all(content).should eq "\0xyz"
      outcome.read.should eq V.ok
      entries, outcome = pair(guest.call("filesystem#[method]descriptor.read-directory", root.as(Component::Resource).borrow))
      entries.read.should eq [V.record({"type" => V.variant("regular-file"), "name" => "a"})]
      entries.read.should be_nil
      outcome.read.should eq V.ok
      _, outcome = pair(guest.call("filesystem#[method]descriptor.read-via-stream", root.as(Component::Resource).borrow, 0_u64))
      ComponentGuest.name_of(outcome.read.as(Component::Values::Result).payload).should eq "is-directory"
    end
  end

  it "bounds how many transfers the guest starts" do
    config = Awsm::WASI::Config.new
    config.max_descriptors = 2
    ComponentGuest.run(3, config) do |guest|
      8.times { guest.call("stdin#read-via-stream") }
      expect_raises(Awsm::Error::Trap, "too many streams in use") { guest.call("stdin#read-via-stream") }
    end
  end
end

describe "monotonic clocks" do
  it "start with the guest unless the host has one" do
    [2, 3].each do |version|
      ComponentGuest.run(version) { |guest| guest.call("clock#now").as(UInt64).should be < 60_000_000_000 }
      config = Awsm::WASI::Config.new
      config.monotonic_clock = -> { 42.hours }
      ComponentGuest.run(version, config) { |guest| guest.call("clock#now").should eq 151_200_000_000_000_u64 }
    end
  end
end

describe "clocks of components" do
  it "are only as exact as configured" do
    [2, 3].each do |version|
      config = Awsm::WASI::Config.new
      config.monotonic_clock = -> { 987_654_321.nanoseconds }
      ComponentGuest.run(version, config) { |guest| guest.call("clock#now").should eq 987_650_000_u64 }
      config.clock_resolution = 1.millisecond
      ComponentGuest.run(version, config) { |guest| guest.call("clock#now").should eq 987_000_000_u64 }
      config.clock_resolution = Time::Span.zero
      expect_raises(ArgumentError, "clock resolution") { ComponentGuest.new(version, config) }
    end
  end
end

describe "WASI 0.3 clocks" do
  it "wait on several fibers at once, bounded in number" do
    config = Awsm::WASI::Config.new
    config.max_descriptors = 1
    ComponentGuest.run(3, config) do |guest|
      results = Channel(String?).new(5)
      start = Time.instant
      5.times do
        spawn do
          guest.call("clock#wait-for", 50_000_000_u64)
          results.send(nil)
        rescue ex : Awsm::Error::Trap
          results.send(ex.message)
        end
      end
      messages = Array.new(5) { results.receive }
      messages.compact.first.should contain("too many calls in progress")
      (Time.instant - start).should be < 1.second
    end
  end

  it "stop waiting when the guest is closed" do
    guest = ComponentGuest.new(3)
    failure = Channel(Exception?).new
    spawn do
      guest.call("clock#wait-for", UInt64::MAX)
      failure.send(nil)
    rescue ex
      failure.send(ex)
    end
    Fiber.yield
    guest.close
    failure.receive.should be_a(Component::LockedDown)
  end
end

describe "network access of components" do
  it "is denied by default" do
    ComponentGuest.run(3) do |guest|
      ipv4 = V.enum("ipv4")
      guest.try("sockets#[static]tcp-socket.create", ipv4).should eq ComponentGuest.failure("access-denied")
      guest.try("lookup#resolve-addresses", "localhost").should eq ComponentGuest.failure("access-denied")
    end
  end
end

describe "wasi:random" do
  it "refuses requests that would exhaust memory" do
    ComponentGuest.run(2) do |guest|
      guest.call("random#get-random-bytes", 16_u64).as(Bytes).size.should eq 16
      expect_raises(Awsm::Error::Trap) { guest.call("random#get-random-bytes", UInt64::MAX) }
    end
  end
end

describe "timezones of components" do
  it "are not revealed" do
    ComponentGuest.run(2) do |guest|
      now = guest.call("wall-clock#now").not_nil!
      guest.call("timezone#display", now).should eq V.record({"utc-offset" => 0, "name" => "UTC", "in-daylight-saving-time" => false})
      guest.call("timezone#utc-offset", now).should eq 0
    end
    ComponentGuest.run(3) do |guest|
      guest.call("timezone#iana-id").should eq V.none
      guest.call("timezone#utc-offset", guest.call("system-clock#now").not_nil!).should eq V.none
      guest.call("timezone#to-debug-string").should eq "unknown"
    end
  end
end

describe "WASI 0.2 files" do
  it "are listed one by one, and have hashes that tell when they change" do
    provider = VFS.memory
    config = Awsm::WASI::Config.new
    config.preopen("/", vfs: provider)
    ComponentGuest.run(2, config) do |guest|
      root = guest.directories.first
      file = guest.open(root, "a", "create", access: {"read", "write"}).not_nil!
      guest.file("create-directory-at", root, "d").should be_nil
      entries = resource(guest.file("read-directory", root))
      names = Array.new(3) { guest.try("filesystem#[method]directory-entry-stream.read-directory-entry", entries.borrow) }
      names.should eq [V.some(V.record({"type" => V.enum("regular-file"), "name" => "a"})), V.some(V.record({"type" => V.enum("directory"), "name" => "d"})), V.none]

      hash = guest.file("metadata-hash", file)
      follow = V.flags(["symlink-follow"])
      guest.file("metadata-hash-at", root, follow, "a").should eq hash
      guest.file("metadata-hash-at", root, follow, "d").should_not eq hash
      guest.file("metadata-hash-at", root, follow, "b").should eq ComponentGuest.failure("no-entry")
      output = resource(guest.file("write-via-stream", file, 0_u64))
      guest.try("streams#[method]output-stream.blocking-write-and-flush", output.borrow, "text".to_slice).should be_nil
      guest.file("metadata-hash", file).should_not eq hash
    end
  end
end

private class DeniedInput < IO
  def read(slice : Bytes) : Int32
    raise Awsm::WASI::SystemError.new(Awsm::WASI::ErrorCode::Access)
  end

  def write(slice : Bytes) : Nil
  end
end

describe "WASI 0.2 errors" do
  it "of streams can be from the network" do
    config = Awsm::WASI::Config.new
    config.stdin = DeniedInput.new
    ComponentGuest.run(2, config) do |guest|
      input = resource(guest.call("stdin#get-stdin"))
      result = guest.call("streams#[method]input-stream.blocking-read", input.borrow, 1_u64).as(Component::Values::Result)
      error = resource(result.payload.as(Component::Values::Variant).payload)
      guest.call("network#network-error-code", error.borrow).should eq V.some(V.enum("access-denied"))
    end
  end
end
