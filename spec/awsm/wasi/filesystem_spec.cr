require "../../spec_helper"
require "file_utils"

describe "Awsm::WASI::Filesystem" do
  describe "FileDescriptor" do
    it "creates a file descriptor for a regular file" do
      File.write("spec/fixtures/test_file.txt", "test content")
      vfs = VFS.local

      file = File.new("spec/fixtures/test_file.txt", "r")
      fd = Awsm::WASI::Filesystem::FileDescriptor.new(
        file,
        "spec/fixtures/test_file.txt",
        Awsm::WASI::Filesystem::DescriptorFlags::Read,
        vfs
      )

      fd.descriptor_type.should eq(Awsm::WASI::Filesystem::DescriptorType::RegularFile)
      fd.path.should eq("spec/fixtures/test_file.txt")

      fd.close
      File.delete("spec/fixtures/test_file.txt")
    end

    it "creates a file descriptor for a directory" do
      Dir.mkdir_p("spec/fixtures/test_dir")
      vfs = VFS.local

      fd = Awsm::WASI::Filesystem::FileDescriptor.new(
        "spec/fixtures/test_dir",
        Awsm::WASI::Filesystem::DescriptorType::Directory,
        Awsm::WASI::Filesystem::DescriptorFlags::Read,
        vfs
      )

      fd.descriptor_type.should eq(Awsm::WASI::Filesystem::DescriptorType::Directory)

      fd.close
      Dir.delete("spec/fixtures/test_dir")
    end

    it "gets file stat information" do
      File.write("spec/fixtures/stat_test.txt", "test content")
      vfs = VFS.local

      fd = Awsm::WASI::Filesystem::FileDescriptor.new(
        "spec/fixtures/stat_test.txt",
        Awsm::WASI::Filesystem::DescriptorType::RegularFile,
        Awsm::WASI::Filesystem::DescriptorFlags::Read,
        vfs
      )

      result = fd.stat
      result.ok?.should be_true

      stat = result.unwrap
      stat.size.should eq(12_u64)
      stat.file_type.should eq(Awsm::WASI::Filesystem::DescriptorType::RegularFile)

      File.delete("spec/fixtures/stat_test.txt")
    end

    it "reads from a file" do
      File.write("spec/fixtures/read_test.txt", "hello world")
      vfs = VFS.local

      file = File.new("spec/fixtures/read_test.txt", "r")
      fd = Awsm::WASI::Filesystem::FileDescriptor.new(
        file,
        "spec/fixtures/read_test.txt",
        Awsm::WASI::Filesystem::DescriptorFlags::Read,
        vfs
      )

      result = fd.read(5_u64)
      result.ok?.should be_true

      data = result.unwrap
      String.new(data).should eq("hello")

      fd.close
      File.delete("spec/fixtures/read_test.txt")
    end

    it "writes to a file" do
      vfs = VFS.local
      file = File.new("spec/fixtures/write_test.txt", "w")
      fd = Awsm::WASI::Filesystem::FileDescriptor.new(
        file,
        "spec/fixtures/write_test.txt",
        Awsm::WASI::Filesystem::DescriptorFlags::Write,
        vfs
      )

      data = "test data".to_slice
      result = fd.write(data)
      result.ok?.should be_true
      result.unwrap.should eq(9_u64)

      fd.close

      File.read("spec/fixtures/write_test.txt").should eq("test data")
      File.delete("spec/fixtures/write_test.txt")
    end

    it "reads directory entries" do
      Dir.mkdir_p("spec/fixtures/dir_test")
      File.write("spec/fixtures/dir_test/file1.txt", "content")
      File.write("spec/fixtures/dir_test/file2.txt", "content")
      vfs = VFS.local

      fd = Awsm::WASI::Filesystem::FileDescriptor.new(
        "spec/fixtures/dir_test",
        Awsm::WASI::Filesystem::DescriptorType::Directory,
        Awsm::WASI::Filesystem::DescriptorFlags::Read,
        vfs
      )

      result = fd.read_dir
      result.ok?.should be_true

      entries = result.unwrap
      entries.size.should eq(2)
      entries.map(&.name).sort.should eq(["file1.txt", "file2.txt"])

      fd.close
      File.delete("spec/fixtures/dir_test/file1.txt")
      File.delete("spec/fixtures/dir_test/file2.txt")
      Dir.delete("spec/fixtures/dir_test")
    end
  end
end

describe "Awsm::WASI::Context filesystem" do
  it "adds preopened directories" do
    Dir.mkdir_p("spec/fixtures/preopen_test")

    ctx = Awsm::WASI::Context.new(preopen_dirs: ["spec/fixtures/preopen_test"])

    ctx.preopens.size.should eq(1)
    ctx.preopens[0].path.should eq("spec/fixtures/preopen_test")

    Dir.delete("spec/fixtures/preopen_test")
  end

  it "opens a file for reading" do
    File.write("spec/fixtures/open_test.txt", "test content")

    ctx = Awsm::WASI::Context.new
    result = ctx.open_file("spec/fixtures/open_test.txt", Awsm::WASI::Filesystem::OpenFlags::None)

    result.ok?.should be_true
    handle = result.unwrap
    handle.should be > 0_u32

    ctx.close_fd(handle)
    File.delete("spec/fixtures/open_test.txt")
  end

  it "creates and writes to a new file" do
    ctx = Awsm::WASI::Context.new
    result = ctx.open_file(
      "spec/fixtures/create_test.txt",
      Awsm::WASI::Filesystem::OpenFlags::Create | Awsm::WASI::Filesystem::OpenFlags::Truncate
    )

    result.ok?.should be_true
    handle = result.unwrap

    write_result = ctx.file_write(handle, "new content".to_slice)
    write_result.ok?.should be_true
    write_result.unwrap.should eq(11_u64)

    ctx.close_fd(handle)

    File.read("spec/fixtures/create_test.txt").should eq("new content")
    File.delete("spec/fixtures/create_test.txt")
  end

  it "reads from an opened file" do
    File.write("spec/fixtures/ctx_read_test.txt", "hello world")

    ctx = Awsm::WASI::Context.new
    open_result = ctx.open_file("spec/fixtures/ctx_read_test.txt", Awsm::WASI::Filesystem::OpenFlags::None)
    handle = open_result.unwrap

    read_result = ctx.file_read(handle, 5_u64)
    read_result.ok?.should be_true
    String.new(read_result.unwrap).should eq("hello")

    ctx.close_fd(handle)
    File.delete("spec/fixtures/ctx_read_test.txt")
  end

  it "gets file stat" do
    File.write("spec/fixtures/ctx_stat_test.txt", "test content")

    ctx = Awsm::WASI::Context.new
    open_result = ctx.open_file("spec/fixtures/ctx_stat_test.txt", Awsm::WASI::Filesystem::OpenFlags::None)
    handle = open_result.unwrap

    stat_result = ctx.file_stat(handle)
    stat_result.ok?.should be_true

    stat = stat_result.unwrap
    stat.size.should eq(12_u64)
    stat.file_type.should eq(Awsm::WASI::Filesystem::DescriptorType::RegularFile)

    ctx.close_fd(handle)
    File.delete("spec/fixtures/ctx_stat_test.txt")
  end

  it "opens and reads a directory" do
    Dir.mkdir_p("spec/fixtures/ctx_dir_test")
    File.write("spec/fixtures/ctx_dir_test/file1.txt", "content")
    File.write("spec/fixtures/ctx_dir_test/file2.txt", "content")

    ctx = Awsm::WASI::Context.new
    open_result = ctx.open_dir("spec/fixtures/ctx_dir_test")
    handle = open_result.unwrap

    dir_result = ctx.read_dir(handle)
    dir_result.ok?.should be_true

    entries = dir_result.unwrap
    entries.size.should eq(2)
    entries.map(&.name).sort.should eq(["file1.txt", "file2.txt"])

    ctx.close_fd(handle)
    File.delete("spec/fixtures/ctx_dir_test/file1.txt")
    File.delete("spec/fixtures/ctx_dir_test/file2.txt")
    Dir.delete("spec/fixtures/ctx_dir_test")
  end

  it "returns error for non-existent file" do
    ctx = Awsm::WASI::Context.new
    result = ctx.open_file("spec/fixtures/nonexistent.txt", Awsm::WASI::Filesystem::OpenFlags::None)

    result.err?.should be_true
    result.unwrap_err.should eq(Awsm::WASI::Errno::NoEnt)
  end

  it "returns error for invalid file descriptor" do
    ctx = Awsm::WASI::Context.new
    result = ctx.file_read(9999_u32, 100_u64)

    result.err?.should be_true
    result.unwrap_err.should eq(Awsm::WASI::Errno::BadF)
  end
end
