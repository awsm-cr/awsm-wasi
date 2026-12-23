require "vfs"
require "./types"
require "../common/resource_table"
require "../common/io"

# WASI Preview 1 (`wasi_snapshot_preview1`) namespace.
#
# ```
# vfs = VFS.memory
# fd = Awsm::WASI::Preview1::Filesystem::FileDescriptor.new(
#   "/", Awsm::WASI::Preview1::Filesystem::DescriptorType::Directory,
#   Awsm::WASI::Preview1::Filesystem::DescriptorFlags::Read, vfs
# )
# ```
module Awsm::WASI::Preview1
  # WASI Preview 1 filesystem types and descriptor resources.
  #
  # Implements `wasi_snapshot_preview1` file descriptor operations (`fd_read`,
  # `fd_write`, `fd_seek`, `fd_pread`, `fd_pwrite`, `fd_readdir`, `fd_filestat_get`,
  # `fd_sync`, `fd_datasync`) backed by a pluggable `VFS::FileSystem`.
  #
  # ```
  # flags = Awsm::WASI::Preview1::Filesystem::OpenFlags::Create |
  #         Awsm::WASI::Preview1::Filesystem::OpenFlags::Truncate
  # ```
  module Filesystem
    # File descriptor handle type (`UInt32`).
    alias Descriptor = UInt32

    # WASI file descriptor type (`filetype` in `wasi_snapshot_preview1`).
    #
    # ```
    # t = Awsm::WASI::Preview1::Filesystem::DescriptorType::RegularFile
    # t.regular_file? # => true
    # ```
    enum DescriptorType : UInt8
      Unknown      = 0
      BlockDevice  = 1
      CharDevice   = 2
      Directory    = 3
      RegularFile  = 4
      SocketDgram  = 5
      SocketStream = 6
      SymbolicLink = 7
    end

    # Bitflag set describing open file descriptor behavior (`fdflags`).
    #
    # ```
    # flags = Awsm::WASI::Preview1::Filesystem::DescriptorFlags::Read |
    #         Awsm::WASI::Preview1::Filesystem::DescriptorFlags::Write
    # ```
    @[Flags]
    enum DescriptorFlags : UInt16
      Read     = 0x0001
      Write    = 0x0002
      Append   = 0x0004
      DSynch   = 0x0008
      NonBlock = 0x0010
      Sync     = 0x0020
      RSync    = 0x0040
    end

    # Bitflag set controlling how files are opened (`oflags` in `path_open`).
    #
    # ```
    # oflags = Awsm::WASI::Preview1::Filesystem::OpenFlags::Create
    # ```
    @[Flags]
    enum OpenFlags : UInt16
      Create    = 0x0001
      Directory = 0x0002
      Exclusive = 0x0004
      Truncate  = 0x0008
    end

    # Bitflag set representing POSIX-style file permissions.
    #
    # ```
    # perms = Awsm::WASI::Preview1::Filesystem::Permissions::Read |
    #         Awsm::WASI::Preview1::Filesystem::Permissions::Write
    # ```
    @[Flags]
    enum Permissions : UInt16
      Read    = 0x0004
      Write   = 0x0002
      Execute = 0x0001
    end

    # File metadata structure matching `filestat` in `wasi_snapshot_preview1`.
    #
    # ```
    # stat = Awsm::WASI::Preview1::Filesystem::FileStat.new(
    #   file_type: Awsm::WASI::Preview1::Filesystem::DescriptorType::RegularFile,
    #   size: 128_u64
    # )
    # ```
    struct FileStat
      property dev : UInt64
      property ino : UInt64
      property file_type : DescriptorType
      property nlink : UInt64
      property size : FileSize
      property atim : Timestamp
      property mtim : Timestamp
      property ctim : Timestamp

      # Creates a new `FileStat` with the specified metadata fields.
      #
      # - `dev`: Device ID containing the file.
      # - `ino`: File serial (inode) number.
      # - `file_type`: WASI `DescriptorType`.
      # - `nlink`: Number of hard links.
      # - `size`: File size in bytes.
      # - `atim`: Last access timestamp in nanoseconds since Unix epoch.
      # - `mtim`: Last modification timestamp in nanoseconds since Unix epoch.
      # - `ctim`: Last status change timestamp in nanoseconds since Unix epoch.
      def initialize(
        @dev = 0_u64,
        @ino = 0_u64,
        @file_type = DescriptorType::Unknown,
        @nlink = 0_u64,
        @size = 0_u64,
        @atim = 0_u64,
        @mtim = 0_u64,
        @ctim = 0_u64,
      )
      end
    end

    # Single directory entry returned by `FileDescriptor#read_dir`.
    #
    # ```
    # entry = Awsm::WASI::Preview1::Filesystem::DirectoryEntry.new(
    #   "README.md",
    #   Awsm::WASI::Preview1::Filesystem::DescriptorType::RegularFile
    # )
    # ```
    struct DirectoryEntry
      property name : String
      property file_type : DescriptorType

      # Creates a new `DirectoryEntry`.
      #
      # - `name`: Entry basename within its parent directory.
      # - `file_type`: WASI `DescriptorType` of the entry.
      def initialize(@name : String, @file_type : DescriptorType = DescriptorType::Unknown)
      end
    end

    # Open file or directory descriptor resource backed by `VFS::FileSystem`.
    #
    # ```
    # fd = Awsm::WASI::Preview1::Filesystem::FileDescriptor.new(
    #   "/tmp",
    #   Awsm::WASI::Preview1::Filesystem::DescriptorType::Directory,
    #   Awsm::WASI::Preview1::Filesystem::DescriptorFlags::Read,
    #   VFS.memory
    # )
    # ```
    class FileDescriptor
      getter path : String
      getter io : ::IO?
      getter descriptor_type : DescriptorType
      getter flags : DescriptorFlags
      getter vfs : VFS::FileSystem

      # Creates a descriptor without an open `::IO` handle (typically for directories).
      #
      # - `path`: Path within `vfs`.
      # - `descriptor_type`: WASI descriptor type (e.g., `DescriptorType::Directory`).
      # - `flags`: Active `DescriptorFlags`.
      # - `vfs`: Backing `VFS::FileSystem`.
      def initialize(@path : String, @descriptor_type : DescriptorType, @flags : DescriptorFlags, @vfs : VFS::FileSystem)
        @io = nil
      end

      # Creates a regular file descriptor wrapping an open `::IO` handle.
      #
      # - `io`: Open `::IO` stream for the file.
      # - `path`: Path within `vfs`.
      # - `flags`: Active `DescriptorFlags`.
      # - `vfs`: Backing `VFS::FileSystem`.
      def initialize(@io : ::IO, @path : String, @flags : DescriptorFlags, @vfs : VFS::FileSystem)
        @descriptor_type = DescriptorType::RegularFile
      end

      # Get file stat
      def stat : Result(FileStat, Errno)
        begin
          vfs_info = @vfs.provider.info(@path)
          stat = FileStat.new(
            size: vfs_info.size.to_u64,
            atim: vfs_info.modification_time.to_unix_ns.to_u64,
            mtim: vfs_info.modification_time.to_unix_ns.to_u64,
            ctim: vfs_info.modification_time.to_unix_ns.to_u64,
            file_type: vfs_file_type_to_wasi(vfs_info.type),
            nlink: 1_u64,
            dev: 0_u64,
            ino: 0_u64
          )
          Result(FileStat, Errno).ok(stat)
        rescue ex : File::NotFoundError
          Result(FileStat, Errno).err(Errno::NoEnt)
        rescue ex : File::AccessDeniedError
          Result(FileStat, Errno).err(Errno::Access)
        rescue ex
          Result(FileStat, Errno).err(Errno::Io)
        end
      end

      # Read from file
      def read(max_bytes : UInt64) : Result(Bytes, Errno)
        return Result(Bytes, Errno).err(Errno::BadF) unless @io

        begin
          buffer = Bytes.new(max_bytes)
          bytes_read = @io.not_nil!.read(buffer)
          Result(Bytes, Errno).ok(buffer[0, bytes_read])
        rescue ex : ::IO::Error
          Result(Bytes, Errno).err(Errno::Io)
        rescue ex
          Result(Bytes, Errno).err(Errno::Io)
        end
      end

      # Write to file
      def write(data : Bytes) : Result(UInt64, Errno)
        return Result(UInt64, Errno).err(Errno::BadF) unless @io

        begin
          @io.not_nil!.write(data)
          Result(UInt64, Errno).ok(data.size.to_u64)
        rescue ex : ::IO::Error
          Result(UInt64, Errno).err(Errno::Io)
        rescue ex
          Result(UInt64, Errno).err(Errno::Io)
        end
      end

      # Read directory entries
      def read_dir : Result(Array(DirectoryEntry), Errno)
        return Result(Array(DirectoryEntry), Errno).err(Errno::NotDir) unless @descriptor_type.directory?

        begin
          entries = [] of DirectoryEntry
          children = @vfs.provider.children(@path)
          children.each do |name|
            child_path = Path.new(@path, name).to_s
            file_type = begin
              if info = @vfs.provider.info?(child_path)
                vfs_file_type_to_wasi(info.type)
              else
                DescriptorType::Unknown
              end
            rescue
              DescriptorType::Unknown
            end
            entries << DirectoryEntry.new(name, file_type)
          end
          Result(Array(DirectoryEntry), Errno).ok(entries)
        rescue ex : File::NotFoundError
          Result(Array(DirectoryEntry), Errno).err(Errno::NoEnt)
        rescue ex : File::AccessDeniedError
          Result(Array(DirectoryEntry), Errno).err(Errno::Access)
        rescue ex
          Result(Array(DirectoryEntry), Errno).err(Errno::Io)
        end
      end

      # Seek to position in file
      def seek(offset : Int64, whence : ::IO::Seek) : Result(UInt64, Errno)
        return Result(UInt64, Errno).err(Errno::BadF) unless @io
        return Result(UInt64, Errno).err(Errno::IsDir) if @descriptor_type.directory?

        begin
          io = @io.not_nil!
          new_pos = io.seek(offset, whence)
          # seek returns self, so we need to use tell to get position
          actual_pos = io.tell
          Result(UInt64, Errno).ok(actual_pos.to_u64)
        rescue ex : ::IO::Error
          Result(UInt64, Errno).err(Errno::Io)
        rescue ex
          Result(UInt64, Errno).err(Errno::Io)
        end
      end

      # Get current position in file
      def tell : Result(UInt64, Errno)
        return Result(UInt64, Errno).err(Errno::BadF) unless @io
        return Result(UInt64, Errno).err(Errno::IsDir) if @descriptor_type.directory?

        begin
          pos = @io.not_nil!.tell
          Result(UInt64, Errno).ok(pos.to_u64)
        rescue ex : ::IO::Error
          Result(UInt64, Errno).err(Errno::Io)
        rescue ex
          Result(UInt64, Errno).err(Errno::Io)
        end
      end

      # Read from file at specific offset without changing position
      def pread(max_bytes : UInt64, offset : UInt64) : Result(Bytes, Errno)
        return Result(Bytes, Errno).err(Errno::BadF) unless @io
        return Result(Bytes, Errno).err(Errno::IsDir) if @descriptor_type.directory?

        begin
          io = @io.not_nil!
          # Save current position
          saved_pos = io.tell
          # Seek to requested offset
          io.seek(offset.to_i64, ::IO::Seek::Set)
          # Read data
          buffer = Bytes.new(max_bytes)
          bytes_read = io.read(buffer)
          # Restore position
          io.seek(saved_pos, ::IO::Seek::Set)
          Result(Bytes, Errno).ok(buffer[0, bytes_read])
        rescue ex : ::IO::Error
          Result(Bytes, Errno).err(Errno::Io)
        rescue ex
          Result(Bytes, Errno).err(Errno::Io)
        end
      end

      # Write to file at specific offset without changing position
      def pwrite(data : Bytes, offset : UInt64) : Result(UInt64, Errno)
        return Result(UInt64, Errno).err(Errno::BadF) unless @io
        return Result(UInt64, Errno).err(Errno::IsDir) if @descriptor_type.directory?

        begin
          io = @io.not_nil!
          # Save current position
          saved_pos = io.tell
          # Seek to requested offset
          io.seek(offset.to_i64, ::IO::Seek::Set)
          # Write data
          io.write(data)
          # Restore position
          io.seek(saved_pos, ::IO::Seek::Set)
          Result(UInt64, Errno).ok(data.size.to_u64)
        rescue ex : ::IO::Error
          Result(UInt64, Errno).err(Errno::Io)
        rescue ex
          Result(UInt64, Errno).err(Errno::Io)
        end
      end

      # Sync data to storage (fdatasync equivalent - just data)
      def datasync : Result(Nil, Errno)
        return Result(Nil, Errno).err(Errno::BadF) unless @io
        return Result(Nil, Errno).err(Errno::IsDir) if @descriptor_type.directory?

        begin
          @io.not_nil!.flush
          Result(Nil, Errno).ok(nil)
        rescue ex : ::IO::Error
          Result(Nil, Errno).err(Errno::Io)
        rescue ex
          Result(Nil, Errno).err(Errno::Io)
        end
      end

      # Sync data and metadata to storage (fsync equivalent)
      def sync : Result(Nil, Errno)
        return Result(Nil, Errno).err(Errno::BadF) unless @io
        return Result(Nil, Errno).err(Errno::IsDir) if @descriptor_type.directory?

        begin
          @io.not_nil!.flush
          # Note: Crystal's IO#flush doesn't have fsync semantics for metadata
          # but this is the best we can do without direct file descriptor access
          Result(Nil, Errno).ok(nil)
        rescue ex : ::IO::Error
          Result(Nil, Errno).err(Errno::Io)
        rescue ex
          Result(Nil, Errno).err(Errno::Io)
        end
      end

      # Close the descriptor
      def close
        @io.try &.close
      end

      # Convert VFS file type (File::Type) to WASI DescriptorType
      private def vfs_file_type_to_wasi(type : File::Type) : DescriptorType
        case type
        when File::Type::File
          DescriptorType::RegularFile
        when File::Type::Directory
          DescriptorType::Directory
        when File::Type::Symlink
          DescriptorType::SymbolicLink
        when File::Type::CharacterDevice
          DescriptorType::CharDevice
        when File::Type::BlockDevice
          DescriptorType::BlockDevice
        when File::Type::Socket
          DescriptorType::SocketStream
        else
          DescriptorType::Unknown
        end
      end
    end

    # Preopened directory entry mapping a guest path to a descriptor handle.
    #
    # ```
    # preopen = Awsm::WASI::Preview1::Filesystem::PreopenedDirectory.new("/tmp", 3_u32)
    # preopen.path # => "/tmp"
    # ```
    class PreopenedDirectory
      getter path : String
      getter descriptor : UInt32

      # Creates a new `PreopenedDirectory` record.
      #
      # - `path`: Directory path exposed to the guest.
      # - `descriptor`: Descriptor handle in the context's filesystem `ResourceTable`.
      def initialize(@path : String, @descriptor : UInt32)
      end
    end
  end
end
