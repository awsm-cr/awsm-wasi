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

describe "a vfs volume that several guests share" do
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
