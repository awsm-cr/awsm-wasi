# WASI Preview 2: wasi:filesystem/types@0.2.0
# Provides filesystem operations via VFS

require "vfs"

module Awsm::WASI::Preview2
  module Interfaces
    module Filesystem
      # File descriptor type (handle to a resource)
      alias Descriptor = UInt32

      # File type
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

      # File descriptor flags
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

      # File open flags
      @[Flags]
      enum OpenFlags : UInt16
        Create    = 0x0001
        Directory = 0x0002
        Exclusive = 0x0004
        Truncate  = 0x0008
      end

      # File permissions
      @[Flags]
      enum Permissions : UInt16
        Read    = 0x0004
        Write   = 0x0002
        Execute = 0x0001
      end

      # File metadata/stats
      struct FileStat
        property dev : UInt64
        property ino : UInt64
        property file_type : DescriptorType
        property nlink : UInt64
        property size : UInt64
        property atim : UInt64
        property mtim : UInt64
        property ctim : UInt64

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

      # Directory entry
      struct DirectoryEntry
        property name : String
        property file_type : DescriptorType

        def initialize(@name : String, @file_type : DescriptorType = DescriptorType::Unknown)
        end
      end

      # File descriptor resource for Preview 2
      # Uses VFS for actual filesystem operations
      class FileDescriptor
        getter path : String
        getter io : ::IO?
        getter descriptor_type : DescriptorType
        getter flags : DescriptorFlags
        getter vfs : VFS::FileSystem

        # Constructor for directories (no IO handle)
        def initialize(@path : String, @descriptor_type : DescriptorType, @flags : DescriptorFlags, @vfs : VFS::FileSystem)
          @io = nil
        end

        # Constructor for files (with IO handle)
        def initialize(@io : ::IO, @path : String, @flags : DescriptorFlags, @vfs : VFS::FileSystem)
          @descriptor_type = DescriptorType::RegularFile
        end

        # Get file stat
        def stat : WASI::Result(FileStat, WASI::Errno)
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
            WASI::Result(FileStat, WASI::Errno).ok(stat)
          rescue ex : File::NotFoundError
            WASI::Result(FileStat, WASI::Errno).err(WASI::Errno::NoEnt)
          rescue ex : File::AccessDeniedError
            WASI::Result(FileStat, WASI::Errno).err(WASI::Errno::Access)
          rescue ex
            WASI::Result(FileStat, WASI::Errno).err(WASI::Errno::Io)
          end
        end

        # Read from file
        def read(max_bytes : UInt64) : WASI::Result(Bytes, WASI::Errno)
          return WASI::Result(Bytes, WASI::Errno).err(WASI::Errno::BadF) unless @io

          begin
            buffer = Bytes.new(max_bytes)
            bytes_read = @io.not_nil!.read(buffer)
            WASI::Result(Bytes, WASI::Errno).ok(buffer[0, bytes_read])
          rescue ex : ::IO::Error
            WASI::Result(Bytes, WASI::Errno).err(WASI::Errno::Io)
          rescue ex
            WASI::Result(Bytes, WASI::Errno).err(WASI::Errno::Io)
          end
        end

        # Write to file
        def write(data : Bytes) : WASI::Result(UInt64, WASI::Errno)
          return WASI::Result(UInt64, WASI::Errno).err(WASI::Errno::BadF) unless @io

          begin
            @io.not_nil!.write(data)
            WASI::Result(UInt64, WASI::Errno).ok(data.size.to_u64)
          rescue ex : ::IO::Error
            WASI::Result(UInt64, WASI::Errno).err(WASI::Errno::Io)
          rescue ex
            WASI::Result(UInt64, WASI::Errno).err(WASI::Errno::Io)
          end
        end

        # Read directory entries
        def read_dir : WASI::Result(Array(DirectoryEntry), WASI::Errno)
          return WASI::Result(Array(DirectoryEntry), WASI::Errno).err(WASI::Errno::NotDir) unless @descriptor_type.directory?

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
            WASI::Result(Array(DirectoryEntry), WASI::Errno).ok(entries)
          rescue ex : File::NotFoundError
            WASI::Result(Array(DirectoryEntry), WASI::Errno).err(WASI::Errno::NoEnt)
          rescue ex : File::AccessDeniedError
            WASI::Result(Array(DirectoryEntry), WASI::Errno).err(WASI::Errno::Access)
          rescue ex
            WASI::Result(Array(DirectoryEntry), WASI::Errno).err(WASI::Errno::Io)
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

      # Preopened directory resource
      class PreopenedDirectory
        getter path : String
        getter descriptor : UInt32

        def initialize(@path : String, @descriptor : UInt32)
        end
      end
    end
  end
end
