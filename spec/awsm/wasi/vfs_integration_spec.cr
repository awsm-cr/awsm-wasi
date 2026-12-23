require "../../spec_helper"
require "file_utils"

describe "WASI VFS Integration" do
  describe "Preview 1 with Local VFS" do
    it "uses local filesystem by default" do
      File.write("spec/fixtures/vfs_local_test.txt", "test content")

      ctx = Awsm::WASI::Context.new
      ctx.vfs.provider.class.name.should contain("Local")

      result = ctx.open_file("spec/fixtures/vfs_local_test.txt", Awsm::WASI::Filesystem::OpenFlags::None)
      result.ok?.should be_true

      handle = result.unwrap
      read_result = ctx.file_read(handle, 12_u64)
      read_result.ok?.should be_true
      String.new(read_result.unwrap).should eq("test content")

      ctx.close_fd(handle)
      File.delete("spec/fixtures/vfs_local_test.txt")
    end

    it "can be explicitly configured with local VFS" do
      File.write("spec/fixtures/vfs_explicit_local.txt", "explicit test")

      ctx = Awsm::WASI::Context.build
        .local_fs
        .build

      result = ctx.open_file("spec/fixtures/vfs_explicit_local.txt", Awsm::WASI::Filesystem::OpenFlags::None)
      result.ok?.should be_true

      handle = result.unwrap
      read_result = ctx.file_read(handle, 13_u64)
      String.new(read_result.unwrap).should eq("explicit test")

      ctx.close_fd(handle)
      File.delete("spec/fixtures/vfs_explicit_local.txt")
    end

    it "adds preopened directories with local VFS" do
      Dir.mkdir_p("spec/fixtures/vfs_preopen_test")

      ctx = Awsm::WASI::Context.new(preopen_dirs: ["spec/fixtures/vfs_preopen_test"])

      ctx.preopens.size.should eq(1)
      ctx.preopens[0].path.should eq("spec/fixtures/vfs_preopen_test")

      Dir.delete("spec/fixtures/vfs_preopen_test")
    end
  end

  describe "Preview 1 with Memory VFS" do
    it "uses in-memory filesystem for isolation" do
      ctx = Awsm::WASI::Context.build
        .memory_fs
        .build

      ctx.vfs.provider.class.name.should contain("Memory")

      # Create a file in memory
      result = ctx.open_file(
        "/test_file.txt",
        Awsm::WASI::Filesystem::OpenFlags::Create | Awsm::WASI::Filesystem::OpenFlags::Truncate
      )
      result.ok?.should be_true

      handle = result.unwrap
      write_result = ctx.file_write(handle, "memory content".to_slice)
      write_result.ok?.should be_true
      write_result.unwrap.should eq(14_u64)

      ctx.close_fd(handle)

      # Read it back
      read_result = ctx.open_file("/test_file.txt", Awsm::WASI::Filesystem::OpenFlags::None)
      read_result.ok?.should be_true

      read_handle = read_result.unwrap
      data_result = ctx.file_read(read_handle, 100_u64)
      String.new(data_result.unwrap).should eq("memory content")

      ctx.close_fd(read_handle)
    end

    it "provides isolated filesystem" do
      # Create file in memory VFS
      ctx = Awsm::WASI::Context.build.memory_fs.build
      ctx.open_file("/isolated.txt", Awsm::WASI::Filesystem::OpenFlags::Create)

      # File should not exist in real filesystem
      File.exists?("/isolated.txt").should be_false
    end

    it "handles directory operations in memory" do
      ctx = Awsm::WASI::Context.build.memory_fs.build

      # Create directory
      ctx.vfs.provider.mkdir("/test_dir", File::Permissions.new(0o755))

      # Open directory
      result = ctx.open_dir("/test_dir")
      result.ok?.should be_true

      handle = result.unwrap

      # Read empty directory
      entries_result = ctx.read_dir(handle)
      entries_result.ok?.should be_true
      entries_result.unwrap.size.should eq(0)

      ctx.close_fd(handle)
    end
  end

  describe "Preview 2 with Local VFS" do
    it "uses local filesystem by default" do
      File.write("spec/fixtures/vfs_p2_local.txt", "preview 2 content")

      ctx = Awsm::WASI::Preview2::Context.build
        .inherit_stdio
        .build

      ctx.vfs.provider.class.name.should contain("Local")

      result = ctx.open_file("spec/fixtures/vfs_p2_local.txt", Awsm::WASI::Preview2::Interfaces::Filesystem::OpenFlags::None)
      result.ok?.should be_true

      handle = result.unwrap
      read_result = ctx.file_read(handle, 17_u64)
      String.new(read_result.unwrap).should eq("preview 2 content")

      ctx.close_fd(handle)
      File.delete("spec/fixtures/vfs_p2_local.txt")
    end

    it "can be configured with local VFS" do
      File.write("spec/fixtures/vfs_p2_explicit.txt", "explicit p2")

      ctx = Awsm::WASI::Preview2::Context.build
        .local_fs
        .build

      result = ctx.open_file("spec/fixtures/vfs_p2_explicit.txt", Awsm::WASI::Preview2::Interfaces::Filesystem::OpenFlags::None)
      result.ok?.should be_true

      handle = result.unwrap
      read_result = ctx.file_read(handle, 11_u64)
      String.new(read_result.unwrap).should eq("explicit p2")

      ctx.close_fd(handle)
      File.delete("spec/fixtures/vfs_p2_explicit.txt")
    end
  end

  describe "Preview 2 with Memory VFS" do
    it "uses in-memory filesystem" do
      ctx = Awsm::WASI::Preview2::Context.build
        .memory_fs
        .build

      ctx.vfs.provider.class.name.should contain("Memory")

      # Create and write file
      result = ctx.open_file(
        "/p2_memory.txt",
        Awsm::WASI::Preview2::Interfaces::Filesystem::OpenFlags::Create | Awsm::WASI::Preview2::Interfaces::Filesystem::OpenFlags::Truncate
      )
      result.ok?.should be_true

      handle = result.unwrap
      write_result = ctx.file_write(handle, "p2 memory data".to_slice)
      write_result.ok?.should be_true

      ctx.close_fd(handle)

      # Read back
      read_result = ctx.open_file("/p2_memory.txt", Awsm::WASI::Preview2::Interfaces::Filesystem::OpenFlags::None)
      read_handle = read_result.unwrap
      data = ctx.file_read(read_handle, 100_u64).unwrap
      String.new(data).should eq("p2 memory data")

      ctx.close_fd(read_handle)
    end

    it "provides isolation from real filesystem" do
      ctx = Awsm::WASI::Preview2::Context.build.memory_fs.build

      # Create file in memory
      ctx.open_file("/p2_isolated.txt", Awsm::WASI::Preview2::Interfaces::Filesystem::OpenFlags::Create)

      # Should not exist in real filesystem
      File.exists?("/p2_isolated.txt").should be_false
    end

    it "handles preopened directories in memory" do
      ctx = Awsm::WASI::Preview2::Context.build.memory_fs.build

      # Create directory in memory VFS
      ctx.vfs.provider.mkdir("/preopen_dir", File::Permissions.new(0o755))

      # Add as preopen
      result = ctx.add_preopen("/preopen_dir")
      result.ok?.should be_true

      ctx.preopens.size.should eq(1)
      ctx.preopens[0].path.should eq("/preopen_dir")
    end
  end

  describe "FileDescriptor with VFS" do
    it "creates file descriptor with VFS reference" do
      vfs = VFS.memory

      # Create file in memory VFS
      io = vfs.provider.open("/test.txt", "w")
      io.print("test")
      io.close

      # Open for reading
      io = vfs.provider.open("/test.txt", "r")
      fd = Awsm::WASI::Preview1::Filesystem::FileDescriptor.new(
        io,
        "/test.txt",
        Awsm::WASI::Preview1::Filesystem::DescriptorFlags::Read,
        vfs
      )

      fd.vfs.should eq(vfs)
      fd.path.should eq("/test.txt")

      read_result = fd.read(4_u64)
      read_result.ok?.should be_true
      String.new(read_result.unwrap).should eq("test")

      fd.close
    end

    it "gets file stats via VFS" do
      vfs = VFS.memory
      vfs.provider.write("/stat_test.txt", "content here")

      fd = Awsm::WASI::Preview1::Filesystem::FileDescriptor.new(
        "/stat_test.txt",
        Awsm::WASI::Preview1::Filesystem::DescriptorType::RegularFile,
        Awsm::WASI::Preview1::Filesystem::DescriptorFlags::Read,
        vfs
      )

      stat_result = fd.stat
      stat_result.ok?.should be_true

      stat = stat_result.unwrap
      stat.size.should eq(12_u64)
      stat.file_type.should eq(Awsm::WASI::Preview1::Filesystem::DescriptorType::RegularFile)
    end

    it "reads directory entries via VFS" do
      vfs = VFS.memory
      vfs.provider.mkdir("/test_dir", File::Permissions.new(0o755))
      vfs.provider.write("/test_dir/file1.txt", "content1")
      vfs.provider.write("/test_dir/file2.txt", "content2")

      fd = Awsm::WASI::Preview1::Filesystem::FileDescriptor.new(
        "/test_dir",
        Awsm::WASI::Preview1::Filesystem::DescriptorType::Directory,
        Awsm::WASI::Preview1::Filesystem::DescriptorFlags::Read,
        vfs
      )

      result = fd.read_dir
      result.ok?.should be_true

      entries = result.unwrap
      entries.size.should eq(2)
      entries.map(&.name).sort.should eq(["file1.txt", "file2.txt"])
    end
  end

  describe "Error handling with VFS" do
    it "returns NoEnt error for non-existent files in memory VFS" do
      ctx = Awsm::WASI::Context.build.memory_fs.build

      result = ctx.open_file("/nonexistent.txt", Awsm::WASI::Filesystem::OpenFlags::None)
      result.err?.should be_true
      result.unwrap_err.should eq(Awsm::WASI::Errno::NoEnt)
    end

    it "returns NotDir error for non-directory" do
      vfs = VFS.memory
      vfs.provider.write("/file.txt", "content")

      fd = Awsm::WASI::Preview1::Filesystem::FileDescriptor.new(
        "/file.txt",
        Awsm::WASI::Preview1::Filesystem::DescriptorType::RegularFile,
        Awsm::WASI::Preview1::Filesystem::DescriptorFlags::Read,
        vfs
      )

      result = fd.read_dir
      result.err?.should be_true
      result.unwrap_err.should eq(Awsm::WASI::Errno::NotDir)
    end
  end
end
