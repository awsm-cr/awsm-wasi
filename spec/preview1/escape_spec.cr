require "./guest"

private alias Errno = Awsm::WASI::Preview1::Errno

# Two sandboxes and a secret side by side in one host directory.
private def with_guest(&)
  outer = File.realpath(Dir.tempdir) + "/" + Path[File.tempname("awsm-p1")].basename
  Dir.mkdir_p("#{outer}/box/sub")
  Dir.mkdir_p("#{outer}/other")
  File.write("#{outer}/secret", "secret")
  File.write("#{outer}/box/file", "data")
  config = Awsm::WASI::Config.new
  config.preopen("/", host: "#{outer}/box")
  config.preopen("/ro", host: "#{outer}/other", read_only: true)
  begin
    yield outer, Preview1Guest.new(config)
  ensure
    FileUtils.rm_rf(outer)
  end
end

describe "preview1 containment" do
  it "grants nothing by default" do
    guest = Preview1Guest.new
    guest.call("fd_prestat_get", 3, 0).should eq Errno::BadDescriptor
    guest.open("/etc/passwd").should eq Errno::BadDescriptor
    guest.call("args_sizes_get", 0, 4).should eq Errno::Success
    {guest.u32(0), guest.u32(4)}.should eq({0, 0})
    guest.call("environ_sizes_get", 0, 4).should eq Errno::Success
    {guest.u32(0), guest.u32(4)}.should eq({0, 0})
    guest.read(0).should eq ""
    guest.write(1, "discarded").should eq 9
  end

  it "refuses every path out of the preopen, in every call" do
    with_guest do |outer, guest|
      File.symlink("#{outer}/secret", "#{outer}/box/absolute")
      File.symlink("../secret", "#{outer}/box/relative")
      File.symlink("../planted", "#{outer}/box/dangling")
      File.symlink("..", "#{outer}/box/up")
      escapes = ["#{outer}/secret", "/secret", "../secret", "sub/../../secret", "up/secret", "up/box/file"]
      (escapes + ["absolute", "relative"]).each do |path|
        guest.open(path).should eq Errno::NotPermitted
        guest.call("path_filestat_get", 3, 1, path, 0).should eq Errno::NotPermitted
        guest.call("path_filestat_set_times", 3, 1, path, 0, 0, 5).should eq Errno::NotPermitted
        guest.call("path_link", 3, 1, path, 3, "stolen").should eq Errno::NotPermitted
      end
      escapes.each do |path|
        guest.open(path, oflags: 1).should eq Errno::NotPermitted
        guest.call("path_create_directory", 3, path).should eq Errno::NotPermitted
        guest.call("path_link", 3, 0, "file", 3, path).should eq Errno::NotPermitted
        guest.call("path_readlink", 3, path, 0, 64, 64).should eq Errno::NotPermitted
        guest.call("path_remove_directory", 3, path).should eq Errno::NotPermitted
        guest.call("path_rename", 3, path, 3, "stolen").should eq Errno::NotPermitted
        guest.call("path_rename", 3, "file", 3, path).should eq Errno::NotPermitted
        guest.call("path_symlink", "x", 3, path).should eq Errno::NotPermitted
        guest.call("path_unlink_file", 3, path).should eq Errno::NotPermitted
      end
      guest.open("dangling", oflags: 1).should eq Errno::NotPermitted
      Dir.children(outer).sort.should eq ["box", "other", "secret"]
      Dir.children("#{outer}/box").should_not contain("stolen")
      File.read("#{outer}/secret").should eq "secret"
      File.read("#{outer}/box/file").should eq "data"
    end
  end

  it "neither creates nor reveals absolute link targets" do
    with_guest do |outer, guest|
      File.symlink("#{outer}/secret", "#{outer}/box/absolute")
      guest.call("path_symlink", "#{outer}/secret", 3, "mine").should eq Errno::NotPermitted
      guest.call("path_readlink", 3, "absolute", 0, 64, 64).should eq Errno::NotPermitted
      guest.call("path_symlink", "../secret", 3, "mine").should eq Errno::Success
      guest.open("mine").should eq Errno::NotPermitted
    end
  end

  it "applies each preopen's rights to renames and links across preopens" do
    with_guest do |outer, guest|
      guest.call("path_rename", 3, "file", 4, "file").should eq Errno::NotPermitted
      guest.call("path_link", 3, 0, "file", 4, "file").should eq Errno::NotPermitted
      File.write("#{outer}/other/locked", "x")
      guest.call("path_rename", 4, "locked", 3, "locked").should eq Errno::NotPermitted
      Dir.children("#{outer}/other").should eq ["locked"]
    end
  end

  it "keeps read-only preopens read-only" do
    with_guest do |outer, guest|
      File.write("#{outer}/other/locked", "x")
      readable = Awsm::WASI::Preview1::Rights::FdRead
      guest.read(guest.open("locked", fd: 4, rights: readable)).should eq "x"
      guest.open("locked", fd: 4).should eq Errno::NotPermitted
      guest.open("locked", fd: 4, rights: readable, oflags: 8).should eq Errno::NotPermitted
      guest.open("new", fd: 4, rights: readable, oflags: 1).should eq Errno::NotPermitted
      guest.call("path_unlink_file", 4, "locked").should eq Errno::NotPermitted
      guest.call("path_create_directory", 4, "d").should eq Errno::NotPermitted
      guest.call("path_filestat_set_times", 4, 0, "locked", 0, 0, 5).should eq Errno::NotPermitted
      guest.call("fd_filestat_set_times", 4, 0, 0, 5).should eq Errno::NotPermitted
      File.read("#{outer}/other/locked").should eq "x"
    end
  end

  it "never lets rights grow back" do
    with_guest do |_, guest|
      guest.call("fd_fdstat_set_rights", 3, Awsm::WASI::Preview1::Rights::PathOpen, 0).should eq Errno::Success
      guest.call("fd_fdstat_set_rights", 3, Awsm::WASI::Preview1::Rights::DIRECTORY, 0).should eq Errno::NotCapable
      guest.open("file").should eq Errno::NotPermitted
      guest.call("path_unlink_file", 3, "file").should eq Errno::NotPermitted
    end
  end

  it "reports bad pointers and oversized requests without allocating for them" do
    with_guest do |_, guest|
      guest.call("random_get", 0, -1).should eq Errno::Fault
      guest.call("random_get", 0x1fffe, 3).should eq Errno::Fault
      guest.call("fd_write", 1, 0x1fffc, 1, 0).should eq Errno::Fault
      guest.call("fd_write", 1, 0, -1, 0).should eq Errno::Invalid
      guest.poke(0, 16_u32)
      guest.poke(4, UInt32::MAX)
      guest.call("fd_read", 0, 0, 1, 8).should eq Errno::Fault
      guest.call("path_open", 3, 0, 0, -1, 0, 0, 0, 0, 0).should eq Errno::NameTooLong
      guest.call("fd_readdir", 3, 0, -1, 0, 0).should eq Errno::Fault
      guest.call("poll_oneoff", 0, 0, -1, 0).should eq Errno::Invalid
      guest.call("poll_oneoff", 0, 0, 4096, 0).should eq Errno::Fault
      guest.call("args_sizes_get", -1, 0).should eq Errno::Fault
    end
  end

  it "bounds the descriptor table" do
    config = Awsm::WASI::Config.new
    config.max_descriptors = 5
    config.preopen("/", vfs: VFS.memory)
    guest = Preview1Guest.new(config)
    guest.open("a", oflags: 1).should eq 4
    guest.open("b", oflags: 1).should eq Errno::TooManyFiles
    guest.call("fd_close", 4).should eq Errno::Success
    guest.open("b", oflags: 1).should eq 4
  end
end
