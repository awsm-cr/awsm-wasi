require "../spec_helper"

private alias FS = Awsm::WASI::FS

private CREATE = FS::OpenOptions.new(read: true, write: true, create: true)

# Runs a block in the middle of every rename.
private class InterruptedProvider < VFS::MemoryProvider
  property during_rename : -> Nil = -> { }

  def rename(old_path : Path | String, new_path : Path | String) : Nil
    during_rename.call
    super
  end
end

private def text(file : FS::File) : String
  buffer = Bytes.new(64)
  String.new(buffer[0, file.pread(buffer, 0_u64)])
end

# Another program that creates each file just before awsm does.
private class ContestedProvider < VFS::MemoryProvider
  def open(path : Path | String, mode : String) : IO
    super(path, "w").tap(&.print("theirs")).close if mode.in?("x", "w")
    super
  end
end

# Keeps the content of an open file with its handle, like clients of a remote store.
private class BufferingProvider < VFS::MemoryProvider
  private class Handle < IO::Memory
  end

  def open(path : Path | String, mode : String) : IO
    super(path, mode).close
    Handle.new.tap do |handle|
      handle.print(super(path, "r").gets_to_end) if mode.starts_with?('r')
    end
  end
end

describe "a vfs volume that several guests share" do
  it "counts deleted files that are still open" do
    provider = VFS::MemoryProvider.new(max_total_bytes: 1000_i64)
    root = FS::VFSDirectory.open(VFS::FileSystem.new(provider)).as(FS::Directory)
    file = root.open_file("a", CREATE)
    file.pwrite("text".to_slice, 0_u64)
    root.unlink("a")
    text(file).should eq "text"
    file.stat.links.should eq 0
    provider.total_bytes.should eq 4
    expect_raises(Awsm::WASI::SystemError) { file.size = 2000_u64 }
    expect_raises(Awsm::WASI::SystemError) { file.pwrite(Bytes.new(2000), 0_u64) }
    file.pwrite("more".to_slice, 4_u64)
    text(file).should eq "textmore"
    file.close
    provider.total_bytes.should eq 0
  end

  it "bounds what it keeps of deleted files itself" do
    root = FS::VFSDirectory.open(VFS::FileSystem.new(BufferingProvider.new), max_file_size: 1000_u64).as(FS::Directory)
    first, second = {"a", "b"}.map do |name|
      root.open_file(name, CREATE).tap(&.size=(600_u64))
    end
    root.unlink("a")
    # There is no room for its content, so it stays.
    expect_raises(Awsm::WASI::SystemError) { root.unlink("b") }.code.should eq Awsm::WASI::ErrorCode::NoSpace
    root.stat("b").size.should eq 600
    second.stat.size.should eq 600
    root.open_file("c", CREATE).close
    expect_raises(Awsm::WASI::SystemError) { root.rename("c", root, "b") }
      .code.should eq Awsm::WASI::ErrorCode::NoSpace
    first.size = 1000_u64
    first.size = 300_u64
    root.unlink("b")
    expect_raises(Awsm::WASI::SystemError) { first.size = 401_u64 }.code.should eq Awsm::WASI::ErrorCode::NoSpace
    second.close
    first.size = 1000_u64
    first.stat.size.should eq 1000
  end

  it "lets the users of a file wait while another guest renames it" do
    provider = InterruptedProvider.new
    root = FS::VFSDirectory.open(VFS::FileSystem.new(provider)).as(FS::Directory)
    file = root.open_file("a", CREATE)
    file.pwrite("text".to_slice, 0_u64)

    started = Channel(Nil).new
    result = Channel(String | Exception).new(1)
    provider.during_rename = -> do
      spawn do
        started.send(nil)
        result.send(text(file))
      rescue ex
        result.send(ex)
      end
      started.receive
      # Time for a read that does not wait to fail.
      sleep 20.milliseconds
    end
    root.rename("a", root, "b")
    result.receive.should eq "text"
  end

  it "keeps the files open when a rename of their directory fails" do
    provider = InterruptedProvider.new
    root = FS::VFSDirectory.open(VFS::FileSystem.new(provider)).as(FS::Directory)
    root.mkdir("from")
    from = root.open_directory("from")
    files = {"first", "second"}.map { |name| from.open_file(name, CREATE) }
    files.each(&.pwrite("text".to_slice, 0_u64))

    provider.during_rename = -> { raise IO::Error.new("broken") }
    expect_raises(Awsm::WASI::SystemError) { root.rename("from", root, "to") }
    files.each do |file|
      text(file).should eq "text"
      file.pwrite("again".to_slice, 0_u64)
      text(file).should eq "again"
    end
  end

  it "reports a full filesystem to whoever writes" do
    provider = VFS::MemoryProvider.new(max_total_bytes: 100_i64)
    root = FS::VFSDirectory.open(VFS::FileSystem.new(provider)).as(FS::Directory)
    file = root.open_file("a", CREATE)
    file.pwrite("text".to_slice, 0_u64)
    expect_raises(Awsm::WASI::SystemError) { file.pwrite(Bytes.new(200), 0_u64) }
    text(file).should eq "text"
  end

  it "does not empty a file that someone else creates at the same time" do
    root = FS::VFSDirectory.open(VFS::FileSystem.new(ContestedProvider.new)).as(FS::Directory)
    text(root.open_file("a", CREATE)).should eq "theirs"
    exclusive = FS::OpenOptions.new(read: true, write: true, create: true, exclusive: true)
    expect_raises(Awsm::WASI::SystemError) { root.open_file("b", exclusive) }.code.should eq Awsm::WASI::ErrorCode::Exist
  end
end
