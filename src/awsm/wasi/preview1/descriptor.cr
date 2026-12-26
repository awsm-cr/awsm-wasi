require "sync/rw_lock"
require "../streams/input_source"
require "../fs/directory"
require "./rights"

module Awsm::WASI::Preview1
  # The `filetype` enumeration, in ABI order.
  enum FileType : UInt8
    Unknown
    BlockDevice
    CharacterDevice
    Directory
    RegularFile
    SocketDatagram
    SocketStream
    SymbolicLink

    def self.from(type : FS::FileType) : FileType
      case type
      in .unknown?, .fifo?  then Unknown
      in .block_device?     then BlockDevice
      in .character_device? then CharacterDevice
      in .directory?        then Directory
      in .symbolic_link?    then SymbolicLink
      in .regular_file?     then RegularFile
      in .socket?           then SocketStream
      end
    end
  end

  # The `fdflags` of a descriptor, in ABI order.
  @[Flags]
  enum DescriptorFlags : UInt16
    Append
    Dsync
    Nonblock
    Rsync
    Sync
  end

  # :nodoc:
  # An entry of the guest's descriptor table. Operations a kind of descriptor
  # does not support fail with the errno POSIX prescribes.
  abstract class Descriptor
    getter rights : Rights
    getter inheriting : Rights
    property flags : DescriptorFlags
    @rights_lock = Sync::RWLock.new

    def initialize(@rights, @inheriting = Rights::None, @flags = DescriptorFlags::None)
    end

    abstract def type : FileType
    abstract def close : Nil

    # Gives up all rights but these, which must be among those it has. Another
    # thread may be doing the same.
    def restrict(rights : Rights, inheriting : Rights) : Nil
      @rights_lock.write do
        raise CallError.new(Errno::NotCapable) unless @rights.covers?(rights) && @inheriting.covers?(inheriting)
        @rights = rights
        @inheriting = inheriting
      end
    end

    def stat : FS::Metadata
      FS::Metadata.new(FS::FileType::Unknown, 0_u64, 0_u64)
    end

    def read(buffer : Bytes) : Int32
      raise CallError.new(Errno::BadDescriptor)
    end

    def write(bytes : Bytes) : Int32
      raise CallError.new(Errno::BadDescriptor)
    end

    # The pollable for reading and the number of bytes it announces.
    def readable : Pollable
      raise CallError.new(Errno::BadDescriptor)
    end

    def readable_bytes : UInt64
      0_u64
    end

    def writable : Pollable
      raise CallError.new(Errno::BadDescriptor)
    end
  end

  # :nodoc:
  # A directory, preopened when it has a *name*.
  class DirectoryDescriptor < Descriptor
    getter directory : FS::Directory
    getter name : String?
    @listing : FS::Listing?

    def initialize(@directory : FS::Directory, rights : Rights, inheriting : Rights, @name : String? = nil)
      super(rights & Rights::DIRECTORY, inheriting & (Rights::DIRECTORY | Rights::FILE))
    end

    def type : FileType
      FileType::Directory
    end

    def stat : FS::Metadata
      @directory.stat
    end

    # Entries including `.` and `..`. Cookie 0 takes a fresh snapshot and later
    # cookies index into it, so a listing in progress never skips or repeats.
    def listing(cookie : UInt64, listings : FS::Listings) : Array(FS::Entry)
      listing = @listing
      return listing.entries if listing && cookie != 0
      listing.try(&.close)
      @listing = nil
      inode = @directory.stat.inode
      entries = [
        FS::Entry.new(".", FS::FileType::Directory, inode),
        FS::Entry.new("..", FS::FileType::Directory, inode),
      ] + @directory.entries
      @listing = listings.open(entries)
      entries
    end

    def close : Nil
      @listing.try(&.close)
      @directory.close
    end
  end

  # :nodoc:
  # An open file with its own cursor.
  class FileDescriptor < Descriptor
    getter file : FS::File
    getter type : FileType
    @position = 0_u64

    def initialize(@file : FS::File, @type : FileType, rights : Rights, flags : DescriptorFlags)
      super(rights & Rights::FILE, Rights::None, flags)
      @lock = Sync::RWLock.new
    end

    def stat : FS::Metadata
      @file.stat
    end

    def position : UInt64
      @lock.read { @position }
    end

    # Moves the cursor by the POSIX rules and returns the new position.
    def seek(offset : Int64, whence : ::IO::Seek) : UInt64
      raise CallError.new(Errno::InvalidSeek) unless type.regular_file?
      @lock.write do
        origin = case whence
                 in .set?     then 0_u64
                 in .current? then @position
                 in .end?     then @file.stat.size
                 end
        target = origin.to_i128 + offset
        raise CallError.new(Errno::Invalid) unless 0 <= target <= Int64::MAX
        @position = target.to_u64
      end
    end

    def read(buffer : Bytes) : Int32
      @lock.write do
        count = @file.pread(buffer, @position)
        @position += count
        count
      end
    end

    def write(bytes : Bytes) : Int32
      @lock.write do
        if flags.append?
          count = @file.append(bytes)
          @position = @file.stat.size
        else
          count = @file.pwrite(bytes, @position)
          @position += count
        end
        flush_if_synchronous
        count
      end
    end

    # Like on Linux, appending wins over *offset*.
    def pwrite(bytes : Bytes, offset : UInt64) : Int32
      count = flags.append? ? @file.append(bytes) : @file.pwrite(bytes, offset)
      flush_if_synchronous
      count
    end

    def readable : Pollable
      ReadyPollable.new
    end

    def readable_bytes : UInt64
      size = @file.stat.size
      size > position ? size - position : 0_u64
    end

    def writable : Pollable
      ReadyPollable.new
    end

    def close : Nil
      @file.close
    end

    private def flush_if_synchronous : Nil
      if flags.sync? || flags.rsync?
        @file.sync
      elsif flags.dsync?
        @file.sync(data_only: true)
      end
    end
  end

  # :nodoc:
  # Standard input, or any other one-way source of bytes.
  class InputDescriptor < Descriptor
    def initialize(@source : InputSource, rights : Rights = Rights::INPUT_STREAM)
      super(rights)
    end

    def type : FileType
      @source.terminal? ? FileType::CharacterDevice : FileType::Unknown
    end

    def read(buffer : Bytes) : Int32
      return @source.read(buffer) unless flags.nonblock?
      @source.try_read(buffer) || raise CallError.new(Errno::Again)
    end

    def readable : Pollable
      @source
    end

    def readable_bytes : UInt64
      @source.available.to_u64
    end

    def close : Nil
      @source.close
    end
  end

  # :nodoc:
  # Standard output or error; nil discards.
  class OutputDescriptor < Descriptor
    # Streams cannot be written to by several threads at once. Descriptors for the
    # same stream need the same *lock*.
    def initialize(@io : ::IO?, @lock : Sync::RWLock)
      super(Rights::OUTPUT_STREAM)
    end

    def type : FileType
      WASI.terminal?(@io) ? FileType::CharacterDevice : FileType::Unknown
    end

    def write(bytes : Bytes) : Int32
      if io = @io
        @lock.write do
          io.write(bytes)
          io.flush
        end
      end
      bytes.size
    end

    def writable : Pollable
      ReadyPollable.new
    end

    # The stream belongs to the host, which may still be using it.
    def close : Nil
    end
  end
end
