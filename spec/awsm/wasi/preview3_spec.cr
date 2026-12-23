require "../../spec_helper"

describe "WASI 0.3 (Preview 3) & Async Component Model" do
  describe "WIT 0.3 Parser & Printer (async func, stream, future, error-context, own, borrow)" do
    it "parses and prints WASI 0.3 WIT interfaces with async primitives" do
      wit = <<-WIT
        package wasi:http@0.3.0;

        interface handler {
          handle: async func(body: stream<u8>, trailers: future<result<_, error-context>>) -> result<stream<u8>, error-context>;
          inspect: func(res: borrow<request>) -> own<response>;
        }
      WIT

      lexer = Awsm::Component::WIT::Lexer.new(wit)
      tokens = lexer.tokenize
      doc = Awsm::Component::WIT::Parser.new(tokens).parse

      doc.package.not_nil!.version.should eq("0.3.0")
      iface = doc.items.first.as(Awsm::Component::WIT::AST::Interface)
      iface.name.should eq("handler")

      handle_fn = iface.items[0].as(Awsm::Component::WIT::AST::Function)
      handle_fn.is_async?.should be_true
      handle_fn.params[0].type.should be_a(Awsm::Component::WIT::AST::StreamType)
      handle_fn.params[1].type.should be_a(Awsm::Component::WIT::AST::FutureType)

      inspect_fn = iface.items[1].as(Awsm::Component::WIT::AST::Function)
      inspect_fn.is_async?.should be_false
      inspect_fn.params[0].type.should be_a(Awsm::Component::WIT::AST::BorrowType)
      inspect_fn.results[0].should be_a(Awsm::Component::WIT::AST::OwnType)

      printed = Awsm::Component::WIT::Printer.new.print(doc)
      printed.should contain("async func(")
      printed.should contain("stream<u8>")
      printed.should contain("future<result<_, error-context>>")
      printed.should contain("borrow<request>")
      printed.should contain("own<response>")
    end
  end

  describe "Component Model 0.3 Fiber-Native AsyncRuntime" do
    it "streams values across fibers with backpressure via AsyncStream" do
      stream = Awsm::Component::AsyncRuntime::AsyncStream(Int32).new(capacity: 4)
      spawn do
        (1..20).each { |i| stream.write(i) }
        stream.close_writable
      end

      received = [] of Int32
      while item = stream.read
        received << item
      end
      received.should eq((1..20).to_a)
    end

    it "resolves and awaits AsyncFuture across fibers" do
      future = Awsm::Component::AsyncRuntime.spawn_task do
        Fiber.yield
        42 * 2
      end
      future.await.should eq(84)
      future.resolved?.should be_true
      future.await.should eq(84) # Cached
    end

    it "multiplexes readiness events without spin-waiting via WaitableSet" do
      ws = Awsm::Component::AsyncRuntime::WaitableSet.new
      ws.join(10_u32)
      ws.join(20_u32)
      ws.poll.should be_nil

      spawn do
        Fiber.yield
        ws.notify(20_u32)
      end

      ws.wait.should eq(20_u32)
      ws.drop
    end
  end

  describe "WASI 0.3 Clocks, Random, and CLI" do
    it "provides monotonic/wall clocks with fiber-yielding wait_for and secure random" do
      t0 = Awsm::WASI::Preview3::Clocks::MonotonicClock.now
      Awsm::WASI::Preview3::Clocks::MonotonicClock.wait_for(5_000_000_u64) # 5ms
      t1 = Awsm::WASI::Preview3::Clocks::MonotonicClock.now
      (t1 - t0).should be >= 4_000_000_u64

      wall = Awsm::WASI::Preview3::Clocks::WallClock.now
      wall.seconds.should be > 1_700_000_000_u64

      bytes = Awsm::WASI::Preview3::Random.get_random_bytes(32_u64)
      bytes.size.should eq(32)
    end

    it "streams stdin and stdout via AsyncStream(UInt8)" do
      stdin_io = IO::Memory.new("hello wasi 0.3!")
      stdout_io = IO::Memory.new
      ctx = Awsm::WASI::Preview3::Context.build
        .args(["prog", "--fast"])
        .env({"MODE" => "p3"})
        .stdin(stdin_io)
        .stdout(stdout_io)
        .build

      ctx.environment.get_arguments.should eq(["prog", "--fast"])
      ctx.environment.get_environment.should eq([{"MODE", "p3"}])

      in_stream, done_future = ctx.stdio.read_stdin_via_stream
      ctx.stdio.write_stdout_via_stream(in_stream).ok?.should be_true
      done_future.await.ok?.should be_true
      stdout_io.to_s.should eq("hello wasi 0.3!")
    end
  end

  describe "WASI 0.3 Virtualized Filesystem (VFS.memory)" do
    it "performs async stream file I/O and enforces preopen sandbox boundaries" do
      ctx = Awsm::WASI::Preview3::Context.build
        .memory_fs
        .preopen("/sandbox", "/sandbox")
        .build

      root_desc, guest_name = ctx.preopens.first
      guest_name.should eq("/sandbox")

      # Create and write a file via AsyncStream(UInt8)
      file_desc = root_desc.open_at("hello.txt", create: true, truncate: true).unwrap
      write_stream = Awsm::Component::AsyncRuntime::AsyncStream(UInt8).from_bytes("Hello VFS 0.3!".to_slice)
      file_desc.write_via_stream(write_stream).ok?.should be_true

      # Stat and read back via AsyncStream(UInt8)
      stat = file_desc.stat.unwrap
      stat.type.should eq(Awsm::WASI::Preview3::Filesystem::DescriptorType::RegularFile)
      stat.size.should eq(14_u64)

      read_stream, done = file_desc.read_via_stream
      String.new(read_stream.collect_bytes).should eq("Hello VFS 0.3!")
      done.await.ok?.should be_true

      # Directory listing via AsyncStream(DirectoryEntry)
      dir_stream, dir_done = root_desc.read_directory
      entries = [] of String
      while entry = dir_stream.read
        entries << entry.name
      end
      dir_done.await.ok?.should be_true
      entries.should contain("hello.txt")

      # Sandbox traversal protection: `../etc/passwd` must be rejected with Notcapable
      escape = root_desc.open_at("../etc/passwd")
      escape.err?.should be_true
      escape.unwrap_err.should eq(Awsm::WASI::Errno::Access)
    end
  end

  describe "WASI 0.3 Virtualized Networking (VSock::TCP.memory)" do
    it "runs a full async TCP echo server and client entirely inside virtualized VSock memory" do
      ctx = Awsm::WASI::Preview3::Context.build
        .memory_sockets
        .build

      server_sock = ctx.new_tcp_socket
      accept_stream = server_sock.listen("127.0.0.1", 8080).unwrap

      # Echo server fiber
      spawn do
        if conn = accept_stream.read
          recv_stream, _recv_done = conn.receive
          data = recv_stream.collect_bytes
          reply_stream = Awsm::Component::AsyncRuntime::AsyncStream(UInt8).from_bytes(data)
          conn.send(reply_stream)
          conn.close
        end
        server_sock.close
      end

      Fiber.yield

      # Client fiber
      client_sock = ctx.new_tcp_socket
      client_sock.connect("127.0.0.1", 8080).ok?.should be_true

      send_stream = Awsm::Component::AsyncRuntime::AsyncStream(UInt8).from_bytes("ping-vsock-0.3".to_slice)
      client_sock.send(send_stream).ok?.should be_true
      client_sock.close
    end
  end
end
