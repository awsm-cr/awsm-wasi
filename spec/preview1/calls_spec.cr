require "./guest"

private alias Errno = Awsm::WASI::Preview1::Errno
private alias Rights = Awsm::WASI::Preview1::Rights

private def memory_guest(namespace = Awsm::WASI::Preview1::MODULE, &)
  fs = VFS.memory
  config = Awsm::WASI::Config.new
  config.preopen("/", vfs: fs)
  yield Preview1Guest.new(config, namespace), fs
end

private def entry_names(guest, used) : Array(String)
  names = [] of String
  offset = 0x1000
  while offset < 0x1000 + used
    length = guest.u32(offset + 16)
    names << String.new(guest.peek(offset + 24, length))
    offset += 24 + length
  end
  names
end

describe Awsm::WASI::Preview1 do
  it "links all 46 functions, and all but sock_accept for wasi_unstable" do
    linker = Awsm::Runtime::Linker.new
    Awsm::WASI::Preview1.link(linker, Awsm::WASI::Preview1::Context.new)
    expected = %w[args_get args_sizes_get clock_res_get clock_time_get environ_get environ_sizes_get
      fd_advise fd_allocate fd_close fd_datasync fd_fdstat_get fd_fdstat_set_flags fd_fdstat_set_rights
      fd_filestat_get fd_filestat_set_size fd_filestat_set_times fd_pread fd_prestat_dir_name fd_prestat_get
      fd_pwrite fd_read fd_readdir fd_renumber fd_seek fd_sync fd_tell fd_write path_create_directory
      path_filestat_get path_filestat_set_times path_link path_open path_readlink path_remove_directory
      path_rename path_symlink path_unlink_file poll_oneoff proc_exit proc_raise random_get sched_yield
      sock_accept sock_recv sock_send sock_shutdown]
    linker.host_functions("wasi_snapshot_preview1").keys.sort!.should eq expected
    linker.host_functions("wasi_unstable").keys.sort!.should eq expected - ["sock_accept"]
  end

  it "passes arguments and environment" do
    config = Awsm::WASI::Config.new
    config.args = ["prog", "é"]
    config.env = {"A" => "1"}
    guest = Preview1Guest.new(config)
    guest.call("args_sizes_get", 0, 4).should eq Errno::Success
    {guest.u32(0), guest.u32(4)}.should eq({2, 8})
    guest.call("args_get", 0, 0x100).should eq Errno::Success
    {guest.u32(0), guest.u32(4)}.should eq({0x100, 0x105})
    guest.peek(0x100, 8).should eq "prog\0é\0".to_slice
    guest.call("environ_sizes_get", 0, 4).should eq Errno::Success
    {guest.u32(0), guest.u32(4)}.should eq({1, 4})
    guest.call("environ_get", 0, 0x100).should eq Errno::Success
    guest.peek(0x100, 4).should eq "A=1\0".to_slice
  end

  it "rejects arguments and variables a guest could misread" do
    [{["a\0b"], {} of String => String}, {[] of String, {"A=B" => "c"}}, {[] of String, {"" => "c"}}].each do |args, env|
      config = Awsm::WASI::Config.new
      config.args = args
      config.env = env
      expect_raises(ArgumentError) { Awsm::WASI::Preview1::Context.new(config) }
    end
  end

  it "reads stdin and writes stdout and stderr" do
    config = Awsm::WASI::Config.new
    config.stdin = IO::Memory.new("hello")
    config.stdout = out = IO::Memory.new
    config.stderr = err = IO::Memory.new
    guest = Preview1Guest.new(config)
    guest.read(0, 3).should eq "hel"
    guest.read(0).should eq "lo"
    guest.read(0).should eq ""
    guest.write(1, "to out").should eq 6
    guest.write(2, "to err").should eq 6
    {out.to_s, err.to_s}.should eq({"to out", "to err"})
    guest.write(0, "x").should eq Errno::BadDescriptor
    guest.read(1).should eq Errno::BadDescriptor
    guest.write(9, "x").should eq Errno::BadDescriptor
    guest.call("fd_seek", 0, 0, 1, 0).should eq Errno::InvalidSeek
  end

  it "does not block on a non-blocking stdin" do
    reader, writer = IO.pipe
    config = Awsm::WASI::Config.new
    config.stdin = reader
    guest = Preview1Guest.new(config)
    guest.call("fd_fdstat_set_flags", 0, 4).should eq Errno::Success
    guest.read(0).should eq Errno::Again
    writer << "now"
    writer.close
    # The clock at 0x200 bounds the wait; stdin at 0x230 should win.
    guest.poke(0x200 + 24, 5_000_000_000_u64)
    guest.poke(0x200 + 16, 1_u32)
    guest.poke(0x230, 7_u64)
    guest.poke(0x230 + 8, 1_u8)
    guest.call("poll_oneoff", 0x200, 0x300, 2, 0).should eq Errno::Success
    guest.u32(0).should eq 1
    guest.u64(0x300).should eq 7
    guest.u64(0x300 + 16).should eq 3
    guest.read(0).should eq "now"
    guest.call("fd_fdstat_set_flags", 0, 0).should eq Errno::Success
    guest.read(0).should eq ""
  end

  it "keeps separate cursors and honours append and positional access" do
    memory_guest do |guest, fs|
      fd = guest.open("a", oflags: 1).as(UInt32)
      guest.write(fd, "hello world").should eq 11
      guest.call("fd_tell", fd, 0).should eq Errno::Success
      guest.u64(0).should eq 11
      guest.call("fd_seek", fd, -5, 2, 0).should eq Errno::Success
      guest.read(fd).should eq "world"
      guest.call("fd_seek", fd, -99, 1, 0).should eq Errno::Invalid
      other = guest.open("a", fdflags: 1).as(UInt32)
      guest.write(other, "!").should eq 1
      guest.vector(0x100, 0x1000, 4)
      guest.call("fd_pread", fd, 0x100, 2, 8, 0).should eq Errno::Success
      String.new(guest.peek(0x1000, guest.u32(0))).should eq "rld!"
      guest.poke(0x1000, "J".to_slice)
      guest.vector(0x100, 0x1000, 1)
      guest.call("fd_pwrite", fd, 0x100, 2, 0, 0).should eq Errno::Success
      guest.call("fd_filestat_set_size", fd, 5).should eq Errno::Success
      guest.call("fd_sync", fd).should eq Errno::Success
      guest.call("fd_datasync", fd).should eq Errno::Success
      guest.call("fd_advise", fd, 0, 0, 3).should eq Errno::Success
      guest.call("fd_advise", fd, 0, 0, 6).should eq Errno::Invalid
      guest.call("fd_allocate", fd, 0, 10).should eq Errno::Unsupported
      guest.call("fd_close", fd).should eq Errno::Success
      guest.call("fd_close", fd).should eq Errno::BadDescriptor
      guest.context.close
      fs.file.read("/a").should eq "Jello"
    end
  end

  it "describes descriptors and files" do
    memory_guest do |guest, _|
      guest.write(guest.open("a", oflags: 1), "abc")
      guest.call("fd_fdstat_get", 3, 0).should eq Errno::Success
      guest.peek(0, 1)[0].should eq 3
      Rights.new(guest.u64(8)).should eq Rights::DIRECTORY
      guest.call("path_filestat_get", 3, 0, "a", 0x100).should eq Errno::Success
      guest.peek(0x110, 1)[0].should eq 4
      {guest.u64(0x118), guest.u64(0x120)}.should eq({1, 3})
      guest.call("fd_filestat_get", 4, 0x200).should eq Errno::Success
      guest.peek(0x200, 40).should eq guest.peek(0x100, 40)
      guest.call("fd_filestat_set_times", 4, 0, 1_000_000_007, 4).should eq Errno::Success
      guest.call("path_filestat_set_times", 3, 0, "a", 0, 0, 3).should eq Errno::Invalid
      guest.call("fd_filestat_get", 4, 0x200).should eq Errno::Success
      guest.u64(0x230).should eq 1_000_000_007
      guest.call("fd_prestat_get", 3, 0).should eq Errno::Success
      {guest.u32(0), guest.u32(4)}.should eq({0, 1})
      guest.call("fd_prestat_dir_name", 3, 0, 0).should eq Errno::NameTooLong
      guest.call("fd_prestat_dir_name", 3, 0, 1).should eq Errno::Success
      guest.call("fd_prestat_get", 4, 0).should eq Errno::BadDescriptor
    end
  end

  it "manipulates directories, links and names" do
    memory_guest do |guest, fs|
      guest.call("path_create_directory", 3, "d").should eq Errno::Success
      guest.call("path_create_directory", 3, "d").should eq Errno::Exist
      guest.write(guest.open("d/f", oflags: 1), "x").should eq 1
      guest.call("path_symlink", "d/f", 3, "l").should eq Errno::Success
      guest.call("path_readlink", 3, "l", 0x100, 2, 0).should eq Errno::Success
      guest.peek(0x100, guest.u32(0)).should eq "d/".to_slice
      guest.read(guest.open("l")).should eq "x"
      guest.open("l", follow: false).should eq Errno::Loop
      guest.call("path_link", 3, 0, "d/f", 3, "hard").should eq Errno::Success
      guest.call("path_rename", 3, "d", 3, "e").should eq Errno::Success
      guest.call("path_remove_directory", 3, "e").should eq Errno::NotEmpty
      guest.call("path_unlink_file", 3, "e").should eq Errno::IsDirectory
      guest.call("path_unlink_file", 3, "e/f").should eq Errno::Success
      guest.call("path_remove_directory", 3, "e").should eq Errno::Success
      fs.dir.children("/").sort!.should eq ["hard", "l"]
    end
  end

  it "lists directories completely through any buffer size" do
    memory_guest do |guest, fs|
      names = Array.new(20) { |index| "entry-#{index}" }
      names.each { |name| fs.file.write("/#{name}", "") }
      [25, 60, 4096].each do |size|
        seen = [] of String
        cookie = 0_u64
        loop do
          guest.call("fd_readdir", 3, 0x1000, size + 0, cookie, 0).should eq Errno::Success
          used = guest.u32(0)
          offset = 0
          while offset + 24 <= used
            length = guest.u32(0x1000 + offset + 16)
            break if offset + 24 + length > used && size > 40
            cookie = guest.u64(0x1000 + offset)
            seen << String.new(guest.peek(0x1000 + offset + 24, length))
            offset += 24 + length
          end
          break if used < size
        end
        seen.size.should eq 22
        seen.uniq.size.should eq 22 if size > 40
      end
      guest.call("fd_readdir", 3, 0x1000, 4096, 0, 0).should eq Errno::Success
      entry_names(guest, guest.u32(0)).sort!.should eq ([".", ".."] + names).sort!
      guest.call("fd_readdir", 3, 0x1000, 4096, UInt64::MAX, 0).should eq Errno::Success
      guest.u32(0).should eq 0
    end
  end

  it "renumbers onto open descriptors only" do
    memory_guest do |guest, _|
      a = guest.open("a", oflags: 1).as(UInt32)
      guest.write(a, "A")
      guest.call("fd_renumber", a, 1).should eq Errno::Success
      guest.write(1, "B").should eq 1
      guest.call("fd_renumber", 1, 9).should eq Errno::BadDescriptor
      guest.call("fd_renumber", 1, 1).should eq Errno::Success
      guest.read(guest.open("a")).should eq "AB"
    end
  end

  it "tells time and refuses CPU clocks" do
    config = Awsm::WASI::Config.new
    config.wall_clock = -> { Time.unix(1234) }
    guest = Preview1Guest.new(config)
    guest.call("clock_time_get", 0, 0, 0).should eq Errno::Success
    guest.u64(0).should eq 1_234_000_000_000
    guest.call("clock_time_get", 1, 0, 0).should eq Errno::Success
    guest.call("clock_time_get", 1, 0, 8).should eq Errno::Success
    guest.u64(8).should be >= guest.u64(0)
    guest.call("clock_res_get", 1, 0).should eq Errno::Success
    guest.u64(0).should be > 0
    [2, 3, 9].each { |id| guest.call("clock_time_get", id, 0, 0).should eq Errno::Invalid }
    guest.call("clock_res_get", 2, 0).should eq Errno::Invalid
  end

  it "tells time only as exactly as configured" do
    config = Awsm::WASI::Config.new
    config.wall_clock = -> { Time.unix_ns(1_234_567_891) }
    config.monotonic_clock = -> { 987_654_321.nanoseconds }
    {5_000_u64 => {1_234_565_000, 987_650_000}, 1_000_000_u64 => {1_234_000_000, 987_000_000}, 1_u64 => {1_234_567_891, 987_654_321}}.each do |resolution, times|
      config.clock_resolution.should eq 5.microseconds if resolution == 5000
      config.clock_resolution = resolution.to_i64.nanoseconds
      guest = Preview1Guest.new(config)
      times.each_with_index do |time, id|
        guest.call("clock_time_get", id, 1, 0).should eq Errno::Success
        guest.u64(0).should eq time
        guest.call("clock_res_get", id, 0).should eq Errno::Success
        guest.u64(0).should eq resolution
      end
    end
  end

  it "tells after waiting that enough time has passed" do
    config = Awsm::WASI::Config.new
    config.clock_resolution = 2.milliseconds
    guest = Preview1Guest.new(config)
    now = -> { guest.call("clock_time_get", 1, 0, 0); guest.u64(0) }
    # Until an instant, and for a duration.
    {1_u16, 0_u16}.each do |flags|
      start = now.call
      guest.poke(0x200 + 16, 1_u32)
      guest.poke(0x200 + 24, flags == 1 ? start + 3_000_001 : 3_000_001_u64)
      guest.poke(0x200 + 40, flags)
      guest.call("poll_oneoff", 0x200, 0x300, 1, 0).should eq Errno::Success
      now.call.should be >= start + 3_000_001
    end
  end

  it "refuses to poll an unknown descriptor or nothing at all" do
    guest = Preview1Guest.new
    guest.poke(0x208, 1_u8)
    guest.poke(0x210, 77_u32)
    guest.call("poll_oneoff", 0x200, 0x300, 1, 0).should eq Errno::BadDescriptor
    guest.call("poll_oneoff", 0x200, 0x300, 0, 0).should eq Errno::Invalid
  end

  it "exits, raises signals and yields" do
    guest = Preview1Guest.new
    expect_raises(Awsm::WASI::Exit) { guest.call("proc_exit", 42) }.code.should eq 42
    expect_raises(Awsm::WASI::Exit) { guest.call("proc_raise", 6) }.code.should eq 134
    guest.call("proc_raise", 16).should eq Errno::Success
    guest.call("proc_raise", 99).should eq Errno::Invalid
    guest.call("sched_yield").should eq Errno::Success
    guest.call("random_get", 0, 64).should eq Errno::Success
    guest.peek(0, 64).should_not eq Bytes.new(64)
  end

  it "uses the older layouts for wasi_unstable" do
    memory_guest(Awsm::WASI::Preview1::UNSTABLE_MODULE) do |guest, _|
      fd = guest.open("a", oflags: 1).as(UInt32)
      guest.write(fd, "abc")
      guest.call("path_filestat_get", 3, 0, "a", 0x100).should eq Errno::Success
      {guest.u32(0x114), guest.u64(0x118)}.should eq({1, 3})
      guest.call("fd_seek", fd, 1, 2, 0).should eq Errno::Success
      guest.read(fd).should eq "bc"
      guest.poke(0x200 + 24, 1_u32)
      guest.poke(0x200 + 32, 1_000_u64)
      guest.call("poll_oneoff", 0x200, 0x300, 1, 0).should eq Errno::Success
      guest.u32(0).should eq 1
    end
  end

  it "accepts, exchanges and shuts down connections over vsock" do
    network = VSock::TCP.memory
    server = network.server.new("127.0.0.1", 0)
    config = Awsm::WASI::Config.new
    config.listen(server)
    guest = Preview1Guest.new(config)
    guest.call("fd_fdstat_set_flags", 3, 4).should eq Errno::Success
    guest.call("sock_accept", 3, 0, 0).should eq Errno::Again
    client = network.socket.new("127.0.0.1", server.local_address.port)
    client << "ping"
    client.flush
    guest.call("fd_fdstat_set_flags", 3, 0).should eq Errno::Success
    guest.call("sock_accept", 3, 0, 0).should eq Errno::Success
    fd = guest.u32(0)
    guest.vector(0x100, 0x1000, 4)
    guest.call("sock_recv", fd, 0x100, 2, 1, 0, 8).should eq Errno::Success
    guest.call("sock_recv", fd, 0x100, 2, 2, 0, 8).should eq Errno::Success
    guest.peek(0x1000, 4).should eq "ping".to_slice
    guest.poke(0x1000, "pong".to_slice)
    guest.call("sock_send", fd, 0x100, 2, 0, 0).should eq Errno::Success
    guest.call("sock_send", fd, 0x100, 2, 1, 0).should eq Errno::Invalid
    guest.call("sock_shutdown", fd, 2).should eq Errno::Success
    client.gets_to_end.should eq "pong"
    guest.call("sock_send", fd, 0x100, 2, 0, 0).should eq Errno::Pipe
    guest.call("sock_shutdown", fd, 0).should eq Errno::Invalid
    guest.call("sock_shutdown", 0, 1).should eq Errno::NotSocket
    guest.call("sock_accept", 0, 0, 0).should eq Errno::NotSocket
    guest.context.close
    client.close
  end
end
