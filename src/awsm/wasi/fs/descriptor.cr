require "digest/sha256"
require "../shared"
require "./paths"

module Awsm::WASI::FS
  # :nodoc:
  # An open file or directory as component guests see it. Its *access* can only
  # shrink on the way from a directory to what is opened beneath it.
  class Descriptor
    include Shared

    # The `descriptor-flags`, in WIT order.
    @[Flags]
    enum Access : UInt8
      Read
      Write
      FileIntegritySync
      DataIntegritySync
      RequestedWriteSync
      MutateDirectory
    end

    # The `open-flags`, in WIT order.
    @[Flags]
    enum OpenFlags : UInt8
      Create
      Directory
      Exclusive
      Truncate
    end

    # What the descriptor allows.
    getter access : Access

    # What was asked for when it was opened.
    getter flags : Access

    # *mutable* tells whether anything reached through this descriptor may change,
    # which is up to the host and not to how the guest opened it.
    def initialize(@node : File | Directory, access : Access, flags : Access = access, @mutable : Bool = access.mutate_directory?)
      @access = access
      @flags = flags
    end

    def type : FileType
      node = @node
      node.is_a?(Directory) ? FileType::Directory : node.stat.type
    end

    def stat : Metadata
      @node.stat
    end

    def set_times(accessed : Time | TimeUpdate, modified : Time | TimeUpdate) : Nil
      require_mutable
      @node.set_times(accessed, modified)
    end

    def sync(data_only : Bool = false) : Nil
      @node.sync(data_only)
    end

    # Whether both descriptors name the same file, however it was reached.
    def same_object?(other : Descriptor) : Bool
      mine, theirs = stat, other.stat
      {mine.device, mine.inode} == {theirs.device, theirs.inode}
    end

    # Changes whenever the file is replaced or modified.
    def metadata_hash : {UInt64, UInt64}
      digest(stat)
    end

    def metadata_hash_at(path : String, follow : Bool) : {UInt64, UInt64}
      digest(stat_at(path, follow))
    end

    # :nodoc:
    def dispose : Nil
      @node.close
    end

    # Reads at most *length* bytes and tells whether they reach the end.
    def read(length : UInt64, offset : UInt64) : {Bytes, Bool}
      buffer = Bytes.new(Math.min(length, Streams::CHUNK))
      count = read(buffer, offset)
      {buffer[0, count], offset + count >= readable_file.stat.size}
    end

    # Returns the number of bytes read, 0 at the end.
    def read(buffer : Bytes, offset : UInt64) : Int32
      readable_file.pread(buffer, offset)
    end

    # Writes all bytes at *offset*, or at the end of the file when it is nil.
    def write(bytes : Bytes, offset : UInt64?) : Nil
      file = writable_file
      until bytes.empty?
        count = offset ? file.pwrite(bytes, offset) : file.append(bytes)
        raise SystemError.new(ErrorCode::Io, "nothing was written") if count == 0
        offset += count if offset
        bytes += count
      end
      if access.file_integrity_sync?
        file.sync
      elsif access.data_integrity_sync?
        file.sync(data_only: true)
      end
    end

    def size=(size : UInt64)
      raise SystemError.new(ErrorCode::Invalid, "not opened for writing") unless checked_output.access.write?
      file.size = size
    end

    # Accepts any range of a file. The hint itself is not passed on.
    def advise : Nil
      check_file
    end

    # Returns itself if it is a file that the host lets the guest change. Whether
    # the guest also opened it for writing shows once it writes.
    def checked_output : self
      check_file
      require_mutable
      self
    end

    # The file, which must have been opened for reading.
    def readable_file : File
      file.tap { raise SystemError.new(ErrorCode::BadDescriptor) unless access.read? }
    end

    # The file, which must have been opened for writing.
    def writable_file : File
      raise SystemError.new(ErrorCode::BadDescriptor) unless checked_output.access.write?
      file
    end

    def entries : Array(Entry)
      raise SystemError.new(ErrorCode::BadDescriptor) unless access.read?
      directory.entries
    end

    def stat_at(path : String, follow : Bool) : Metadata
      Paths.stat(directory, path, follow)
    end

    def set_times_at(path : String, follow : Bool, accessed : Time | TimeUpdate, modified : Time | TimeUpdate) : Nil
      Paths.set_times(mutable_directory, path, follow, accessed, modified)
    end

    def open_at(path : String, follow : Bool, flags : OpenFlags, requested : Access) : Descriptor
      base = directory
      mutates = flags.create? || flags.truncate? || requested.write? || requested.mutate_directory?
      base = mutable_directory if mutates
      # Creating or truncating needs write access, so that is what one gets.
      if (flags.create? || flags.truncate?) && !requested.write?
        requested |= Access::Read | Access::Write
      end
      requested |= Access::Read unless requested.write?
      node = Paths.open(base, path, follow, Paths::OpenMode.new(
        read: requested.read?,
        write: requested.write?,
        create: flags.create?,
        exclusive: flags.exclusive?,
        truncate: flags.truncate?,
        directory: flags.directory?))
      granted = requested & ~(Access::Write | Access::MutateDirectory)
      # Guests, like Rust's standard library, change directories that they opened
      # for reading only, so what a directory allows depends on its parent.
      granted |= node.is_a?(Directory) ? access & Access::MutateDirectory : requested & Access::Write
      Descriptor.new(node, granted, requested & granted, @mutable)
    end

    def create_directory_at(path : String) : Nil
      Paths.mkdir(mutable_directory, path)
    end

    def remove_directory_at(path : String) : Nil
      Paths.rmdir(mutable_directory, path)
    end

    def unlink_file_at(path : String) : Nil
      Paths.unlink(mutable_directory, path)
    end

    def readlink_at(path : String) : String
      Paths.readlink(directory, path)
    end

    def symlink_at(link : String, path : String) : Nil
      Paths.symlink(link, mutable_directory, path)
    end

    def link_at(path : String, follow : Bool, target : Descriptor, new_path : String) : Nil
      Paths.link(mutable_directory, path, follow, target.mutable_directory, new_path)
    end

    def rename_at(path : String, target : Descriptor, new_path : String) : Nil
      Paths.rename(mutable_directory, path, target.mutable_directory, new_path)
    end

    protected def mutable_directory : Directory
      directory.tap { require_mutable }
    end

    private def require_mutable : Nil
      raise SystemError.new(ErrorCode::NotPermitted, "the host granted read access only") unless @mutable
    end

    private def directory : Directory
      @node.as?(Directory) || raise SystemError.new(ErrorCode::NotDirectory)
    end

    # The error that WASI prescribes for writing to a directory.
    private def check_file : Nil
      raise SystemError.new(ErrorCode::BadDescriptor, "not a file") unless @node.is_a?(File)
    end

    # The file. How it was opened does not matter until it is used.
    def file : File
      @node.as?(File) || raise SystemError.new(ErrorCode::IsDirectory)
    end

    private def digest(stat : Metadata) : {UInt64, UInt64}
      digest = Digest::SHA256.digest do |sha|
        {stat.device, stat.inode, stat.size, stat.links, nanoseconds(stat.modified), nanoseconds(stat.changed)}.each do |part|
          sha.update(part.to_s)
          sha.update(",")
        end
      end
      {IO::ByteFormat::LittleEndian.decode(UInt64, digest.to_slice[0, 8]),
       IO::ByteFormat::LittleEndian.decode(UInt64, digest.to_slice[8, 8])}
    end

    private def nanoseconds(time : Time?) : Int128
      time ? time.to_unix_ns : -1_i128
    end
  end
end
