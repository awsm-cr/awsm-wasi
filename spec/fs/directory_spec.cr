require "../spec_helper"

private alias FS = Awsm::WASI::FS

private def with_host_directory(&)
  root = File.tempname("awsm-wasi")
  Dir.mkdir(root)
  begin
    yield FS::HostDirectory.open(root).as(FS::Directory)
  ensure
    FileUtils.rm_rf(root)
  end
end

private def with_vfs_directory(&)
  yield FS::VFSDirectory.open(VFS.memory).as(FS::Directory)
end

private def code(&) : Awsm::WASI::ErrorCode?
  yield
  nil
rescue ex : Awsm::WASI::SystemError
  ex.code
end

private CREATE = FS::OpenOptions.new(read: true, write: true, create: true)

private def write(directory, name, text)
  file = directory.open_file(name, CREATE)
  file.pwrite(text.to_slice, 0_u64)
  file.close
end

private def read(directory, name) : String
  file = directory.open_file(name, FS::OpenOptions.new)
  buffer = Bytes.new(64)
  String.new(buffer[0, file.pread(buffer, 0_u64)]).tap { file.close }
end

{% for backend in %w[host vfs] %}
  describe "#{ {{backend}} } directory" do
    it "reads, writes, appends and resizes files" do
      with_{{backend.id}}_directory do |dir|
        file = dir.open_file("a", CREATE)
        file.pwrite("hello".to_slice, 2_u64).should eq 5
        file.append("!".to_slice).should eq 1
        buffer = Bytes.new(16)
        file.pread(buffer, 0_u64).should eq 8
        buffer[0, 8].should eq "\0\0hello!".to_slice
        file.pread(buffer, 8_u64).should eq 0
        file.stat.size.should eq 8
        file.size = 3_u64
        file.stat.size.should eq 3
        file.sync
        file.sync(data_only: true)
        file.close
        code { file.stat }.should eq Awsm::WASI::ErrorCode::BadDescriptor
        dir.stat("a").size.should eq 3
        dir.stat("a").type.regular_file?.should be_true
      end
    end

    it "applies create, exclusive and truncate" do
      with_{{backend.id}}_directory do |dir|
        code { dir.open_file("a", FS::OpenOptions.new) }.should eq Awsm::WASI::ErrorCode::NoEntry
        write(dir, "a", "one")
        code { dir.open_file("a", CREATE.copy_with(exclusive: true)) }.should eq Awsm::WASI::ErrorCode::Exist
        dir.open_file("a", FS::OpenOptions.new(truncate: true)).close
        dir.stat("a").size.should eq 0
        dir.mkdir("d")
        code { dir.open_file("d", FS::OpenOptions.new) }.should eq Awsm::WASI::ErrorCode::IsDirectory
        code { dir.open_directory("a") }.should eq Awsm::WASI::ErrorCode::NotDirectory
      end
    end

    it "never follows symbolic links" do
      with_{{backend.id}}_directory do |dir|
        write(dir, "real", "x")
        dir.mkdir("sub")
        dir.symlink("real", "link")
        dir.symlink("sub", "sublink")
        dir.readlink("link").should eq "real"
        dir.stat("link").type.symbolic_link?.should be_true
        code { dir.open_file("link", FS::OpenOptions.new) }.should eq Awsm::WASI::ErrorCode::Loop
        [Awsm::WASI::ErrorCode::Loop, Awsm::WASI::ErrorCode::NotDirectory].should contain(code { dir.open_directory("sublink") })
        code { dir.readlink("real") }.should eq Awsm::WASI::ErrorCode::Invalid
      end
    end

    it "keeps open files usable across rename and unlink" do
      with_{{backend.id}}_directory do |dir|
        dir.mkdir("d")
        sub = dir.open_directory("d")
        file = sub.open_file("a", CREATE)
        file.pwrite("one".to_slice, 0_u64)
        dir.rename("d", dir, "e")
        file.append("two".to_slice)
        moved = dir.open_directory("e")
        read(moved, "a").should eq "onetwo"
        moved.unlink("a")
        file.append("three".to_slice)
        file.size = 8_u64
        buffer = Bytes.new(32)
        String.new(buffer[0, file.pread(buffer, 0_u64)]).should eq "onetwoth"
        file.close
        code { moved.stat("a") }.should eq Awsm::WASI::ErrorCode::NoEntry
        moved.entries.should be_empty
      end
    end

    it "enforces rename, unlink and rmdir rules" do
      with_{{backend.id}}_directory do |dir|
        write(dir, "f", "x")
        dir.mkdir("d")
        dir.mkdir("full")
        write(dir.open_directory("full"), "g", "y")
        dir.entries.map(&.name).sort!.should eq %w[d f full]
        code { dir.rmdir("full") }.should eq Awsm::WASI::ErrorCode::NotEmpty
        code { dir.rmdir("f") }.should eq Awsm::WASI::ErrorCode::NotDirectory
        code { dir.unlink("d") }.should eq Awsm::WASI::ErrorCode::IsDirectory
        code { dir.rename("d", dir, "f") }.should eq Awsm::WASI::ErrorCode::NotDirectory
        code { dir.rename("f", dir, "d") }.should eq Awsm::WASI::ErrorCode::IsDirectory
        code { dir.rename("d", dir, "full") }.should eq Awsm::WASI::ErrorCode::NotEmpty
        code { dir.mkdir("d") }.should eq Awsm::WASI::ErrorCode::Exist
        dir.rename("f", dir.open_directory("full"), "h")
        read(dir.open_directory("full"), "h").should eq "x"
        dir.rmdir("d")
      end
    end

    it "sets timestamps and links files" do
      with_{{backend.id}}_directory do |dir|
        write(dir, "f", "x")
        time = Time.unix(1_000_000)
        dir.set_times("f", FS::TimeUpdate::Keep, time)
        dir.stat("f").modified.should eq time
        file = dir.open_file("f", CREATE)
        file.set_times(time, time + 1.second)
        file.stat.modified.should eq time + 1.second
        file.close
        # vfs providers may not track directory times, and must then say so.
        [nil, Awsm::WASI::ErrorCode::Unsupported].should contain(code { dir.set_times(FS::TimeUpdate::Now, FS::TimeUpdate::Now) })
        dir.link("f", dir, "g")
        read(dir, "g").should eq "x"
        code { dir.link("f", dir, "g") }.should eq Awsm::WASI::ErrorCode::Exist
        dir.sync
        dir.dup.stat("g").size.should eq 1
      end
    end

    it "rejects anything but a single component" do
      with_{{backend.id}}_directory do |dir|
        ["", ".", "..", "a/b", "/etc", "a\0b"].each do |name|
          code { dir.stat(name) }.should eq Awsm::WASI::ErrorCode::Invalid
          code { dir.rename("x", dir, name) }.should eq Awsm::WASI::ErrorCode::Invalid
        end
      end
    end
  end
{% end %}

describe FS::VFSDirectory do
  it "bounds file sizes and handles offsets no host supports" do
    dir = FS::VFSDirectory.open(VFS.memory, max_file_size: 10_u64)
    file = dir.open_file("a", CREATE)
    code { file.pwrite("x".to_slice, 10_u64) }.should eq Awsm::WASI::ErrorCode::FileTooLarge
    code { file.pwrite("x".to_slice, UInt64::MAX) }.should eq Awsm::WASI::ErrorCode::Invalid
    code { file.size = 11_u64 }.should eq Awsm::WASI::ErrorCode::FileTooLarge
    code { file.allocate(0_u64, 1_u64) }.should eq Awsm::WASI::ErrorCode::Unsupported
  end

  it "gives every descriptor of a file the same content" do
    dir = FS::VFSDirectory.open(VFS.memory)
    writer = dir.open_file("a", CREATE)
    reader = dir.open_file("a", FS::OpenOptions.new)
    writer.pwrite("abc".to_slice, 0_u64)
    buffer = Bytes.new(8)
    reader.pread(buffer, 0_u64).should eq 3
    dir.stat("a").size.should eq 3
    code { reader.pwrite("x".to_slice, 0_u64) }.should eq Awsm::WASI::ErrorCode::BadDescriptor
  end

  it "confines a subdirectory and refuses other volumes" do
    fs = VFS.memory
    fs.dir.mkdir_p("/data/in")
    fs.file.write("/secret", "s")
    dir = FS::VFSDirectory.open(fs, "/data")
    dir.entries.map(&.name).should eq ["in"]
    other = FS::VFSDirectory.open(VFS.memory)
    code { dir.rename("in", other, "in") }.should eq Awsm::WASI::ErrorCode::CrossDevice
    code { FS::VFSDirectory.open(fs, "/secret") }.should eq Awsm::WASI::ErrorCode::NotDirectory
  end
end
