require "vfs"
require "sync/rw_lock"
require "./file"

module Awsm::WASI::FS
  # :nodoc:
  # A vfs filesystem shared by all capabilities derived from one preopen.
  #
  # vfs is path based and lets every `open` buffer its own copy of a file, so
  # the volume keeps exactly one vfs handle per open path. That makes guest
  # descriptors coherent with each other and lets an open file survive being
  # renamed or unlinked. Changes reach the underlying provider on sync, on
  # last close, and before operations that read the file by path.
  #
  # Paths passed in are absolute, normalized, and contain no symbolic links.
  class VFSVolume
    # Largest file a guest may create; vfs backends may hold files in memory.
    DEFAULT_MAX_FILE_SIZE = 1_u64 << 30

    getter provider : ::VFS::Provider
    getter max_file_size : UInt64
    getter device : UInt64
    @@next_device = Atomic(UInt64).new(1_u64)

    def initialize(filesystem : ::VFS::FileSystem, @max_file_size : UInt64 = DEFAULT_MAX_FILE_SIZE)
      @provider = filesystem.provider
      @device = @@next_device.add(1_u64)
      @open_files = {} of String => VFSNode
      @kept = Atomic(UInt64).new(0_u64)
      @lock = Sync::RWLock.new
    end

    # Runs a namespace operation with exclusive access, translating errors.
    def exclusive(& : -> T) : T forall T
      @lock.write { SystemError.translate { yield } }
    end

    # Returns the shared node for *path*, opening it if this is its first user.
    # Must be called inside `#exclusive`.
    def acquire(path : String, writable : Bool) : VFSNode
      node = @open_files[path]? || (@open_files[path] = VFSNode.new(self, path))
      begin
        node.retain(writable)
      rescue ex
        @open_files.delete(path) if node.unused?
        raise ex
      end
      node
    end

    def release(node : VFSNode) : Nil
      exclusive do
        if node.release && (path = node.path)
          @open_files.delete(path)
        end
      end
    end

    # The open node at *path*, if any. Must be called inside `#exclusive`.
    def node?(path : String) : VFSNode?
      @open_files[path]?
    end

    # Yields to remove the file at *path*. Whoever has it open keeps it.
    def remove(path : String, & : ->) : Nil
      node = @open_files[path]? || return yield
      node.unlink { yield }
      @open_files.delete(path)
    end

    # :nodoc:
    # Accounts for memory with the content of a deleted file. All of them together
    # may take as much as the largest file.
    def keep(size : UInt64, instead_of before : UInt64) : Nil
      used = @kept.add(size &- before) &+ size &- before
      return if size <= before || used <= max_file_size
      @kept.sub(size &- before)
      raise SystemError.new(ErrorCode::NoSpace)
    end

    # Renames *from* to *to*, carrying open files at or below *from* along.
    def rename(from : String, to : String) : Nil
      moved = @open_files.select { |path, _| path == from || path.starts_with?("#{from}/") }
      while_closed(moved.values) do
        remove(to) { @provider.rename(from, to) }
        moved.each do |path, node|
          @open_files.delete(path)
          renamed = to + path[from.size..]
          node.path = renamed
          @open_files[renamed] = node
        end
      end
    end

    # Yields with the handles of *nodes* closed. Reopens every one of them, even
    # if others fail, and raises the first error.
    private def while_closed(nodes : Array(VFSNode), & : ->) : Nil
      suspended = 0
      failure = nil
      begin
        nodes.each do |node|
          suspended += 1
          node.suspend
        end
        yield
      rescue ex
        failure = ex
      end
      nodes.first(suspended).each do |node|
        node.resume
      rescue ex
        failure ||= ex
      end
      raise failure if failure
    end

    def metadata(path : String) : Metadata
      info = @provider.info(path, follow_symlinks: false)
      size = node?(path).try(&.size) || info.size.to_u64!
      Metadata.new(
        type: VFSVolume.file_type(info.type),
        size: size,
        links: 1_u64,
        inode: info.inode || path.hash,
        device: device,
        modified: info.modification_time)
    end

    # Updates timestamps. A provider that cannot store them reports `Unsupported`.
    def set_times(path : String, accessed : Time | TimeUpdate, modified : Time | TimeUpdate) : Nil
      current = @provider.info(path, follow_symlinks: false).modification_time
      raise SystemError.new(ErrorCode::Unsupported) unless @provider.supports_utime?
      begin
        @provider.utime(path, resolve_time(accessed, current), resolve_time(modified, current))
      rescue ex : ::File::NotFoundError
        # The path exists, so the provider cannot store times on this kind of object.
        raise SystemError.new(ErrorCode::Unsupported, cause: ex)
      end
    end

    # vfs does not expose access times; a kept one falls back to *current*.
    private def resolve_time(value : Time | TimeUpdate, current : Time) : Time
      return value if value.is_a?(Time)
      value.as(TimeUpdate).now? ? Time.utc : current
    end

    def self.file_type(type : ::File::Type) : FileType
      case type
      in .file?             then FileType::RegularFile
      in .directory?        then FileType::Directory
      in .symlink?          then FileType::SymbolicLink
      in .socket?           then FileType::Socket
      in .pipe?             then FileType::Fifo
      in .character_device? then FileType::CharacterDevice
      in .block_device?     then FileType::BlockDevice
      in .unknown?          then FileType::Unknown
      end
    end
  end
end
