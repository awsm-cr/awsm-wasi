require "./directory"
require "./vfs_file"

module Awsm::WASI::FS
  # A directory of a vfs filesystem.
  #
  # vfs addresses objects by path only, so unlike `HostDirectory` this
  # capability names a location: if the directory is renamed, it refers to
  # whatever takes its place. Lookups still cannot leave the opened directory,
  # because entries are checked for symbolic links before each use. Guests that
  # must not influence each other need separate vfs filesystems.
  class VFSDirectory < Directory
    # Opens *path* inside *filesystem*.
    def self.open(filesystem : ::VFS::FileSystem, path : String = "/",
                  max_file_size : UInt64 = VFSVolume::DEFAULT_MAX_FILE_SIZE) : VFSDirectory
      volume = VFSVolume.new(filesystem, max_file_size)
      normalized = Path.posix("/").join(path).normalize.to_s
      directory = new(volume, normalized)
      raise SystemError.new(ErrorCode::NotDirectory) unless directory.stat.type.directory?
      directory
    end

    protected getter volume : VFSVolume
    protected getter path : String

    protected def initialize(@volume : VFSVolume, @path : String)
    end

    # :inherit:
    def stat : Metadata
      @volume.exclusive { @volume.metadata(@path) }
    end

    # :inherit:
    def stat(name : String) : Metadata
      at(name) { |path| @volume.metadata(path) }
    end

    # :inherit:
    def open_directory(name : String) : Directory
      at(name) do |path|
        case @volume.metadata(path).type
        when .directory?     then VFSDirectory.new(@volume, path)
        when .symbolic_link? then raise SystemError.new(ErrorCode::Loop)
        else                      raise SystemError.new(ErrorCode::NotDirectory)
        end
      end
    end

    # :inherit:
    def open_file(name : String, options : OpenOptions) : File
      at(name) do |path|
        writable = options.write || options.truncate
        case type = type?(path)
        when Nil
          raise SystemError.new(ErrorCode::NoEntry) unless options.create
          create_file(path, options.exclusive)
        when .symbolic_link?
          raise SystemError.new(options.exclusive ? ErrorCode::Exist : ErrorCode::Loop)
        else
          raise SystemError.new(ErrorCode::Exist) if options.create && options.exclusive
          raise SystemError.new(ErrorCode::IsDirectory) if type.directory?
          raise SystemError.new(ErrorCode::Unsupported) unless type.regular_file?
        end
        node = @volume.acquire(path, writable)
        node.size = 0_u64 if options.truncate
        VFSFile.new(@volume, node, options.read, options.write)
      end
    end

    # :inherit:
    def dup : Directory
      VFSDirectory.new(@volume, @path)
    end

    # :inherit:
    def entries : Array(Entry)
      @volume.exclusive do
        @volume.provider.children(@path).map do |name|
          metadata = @volume.metadata(join(name))
          Entry.new(name, metadata.type, metadata.inode)
        end
      end
    end

    # :inherit:
    def readlink(name : String) : String
      at(name) do |path|
        raise SystemError.new(ErrorCode::Invalid) unless @volume.metadata(path).type.symbolic_link?
        @volume.provider.readlink(path)
      end
    end

    # :inherit:
    def symlink(target : String, name : String) : Nil
      at(name) do |path|
        raise SystemError.new(ErrorCode::Unsupported) unless @volume.provider.supports_symlinks?
        require_missing(path)
        @volume.provider.symlink(target, path)
      end
    end

    # :inherit:
    def mkdir(name : String) : Nil
      at(name) do |path|
        require_missing(path)
        @volume.provider.mkdir(path, ::File::Permissions.new(0o777))
      end
    end

    # :inherit:
    def rmdir(name : String) : Nil
      at(name) do |path|
        raise SystemError.new(ErrorCode::NotDirectory) unless @volume.metadata(path).type.directory?
        raise SystemError.new(ErrorCode::NotEmpty) unless @volume.provider.children(path).empty?
        @volume.provider.rmdir(path)
      end
    end

    # :inherit:
    def unlink(name : String) : Nil
      at(name) do |path|
        raise SystemError.new(ErrorCode::IsDirectory) if @volume.metadata(path).type.directory?
        @volume.provider.delete_file(path)
        @volume.forget(path)
      end
    end

    # :inherit:
    def rename(name : String, target : Directory, new_name : String) : Nil
      pair(name, target, new_name) do |from, to|
        source = @volume.metadata(from).type
        next if from == to
        raise SystemError.new(ErrorCode::Invalid) if to.starts_with?("#{from}/")
        check_replaceable(source, to)
        @volume.rename(from, to)
      end
    end

    # :inherit:
    def link(name : String, target : Directory, new_name : String) : Nil
      pair(name, target, new_name) do |from, to|
        raise SystemError.new(ErrorCode::Unsupported) unless @volume.provider.supports_hard_links?
        type = @volume.metadata(from).type
        raise SystemError.new(ErrorCode::NotPermitted) if type.directory?
        require_missing(to)
        # Linking a symbolic link would link whatever it points at.
        raise SystemError.new(ErrorCode::Unsupported) if type.symbolic_link?
        @volume.node?(from).try(&.sync)
        @volume.provider.link(from, to)
      end
    end

    # :inherit:
    def set_times(accessed : Time | TimeUpdate, modified : Time | TimeUpdate) : Nil
      @volume.exclusive { @volume.set_times(@path, accessed, modified) }
    end

    # :inherit:
    def set_times(name : String, accessed : Time | TimeUpdate, modified : Time | TimeUpdate) : Nil
      at(name) do |path|
        # vfs would follow the link and change its target instead.
        raise SystemError.new(ErrorCode::Unsupported) if @volume.metadata(path).type.symbolic_link?
        @volume.node?(path).try(&.sync)
        @volume.set_times(path, accessed, modified)
      end
    end

    # vfs has no notion of directory durability; entries are visible immediately.
    def sync(data_only : Bool = false) : Nil
    end

    def close : Nil
    end

    private def at(name : String, & : String -> T) : T forall T
      check_name(name)
      @volume.exclusive { yield join(name) }
    end

    private def pair(name : String, target : Directory, new_name : String, & : String, String ->) : Nil
      cross_device! unless target.is_a?(VFSDirectory) && target.volume.same?(@volume)
      check_name(name)
      check_name(new_name)
      @volume.exclusive { yield join(name), target.join(new_name) }
    end

    protected def join(name : String) : String
      @path == "/" ? "/#{name}" : "#{@path}/#{name}"
    end

    # Never empties a file that others, who also use the filesystem, make meanwhile.
    private def create_file(path : String, exclusive : Bool) : Nil
      mode = @volume.provider.supports_exclusive_create? ? "x" : "w"
      @volume.provider.open(path, mode).close
    rescue ex : ::File::AlreadyExistsError
      raise ex if exclusive
    end

    private def type?(path : String) : FileType?
      @volume.provider.info?(path, follow_symlinks: false).try { |info| VFSVolume.file_type(info.type) }
    end

    private def require_missing(path : String) : Nil
      raise SystemError.new(ErrorCode::Exist) if type?(path)
    end

    # Applies the POSIX rules for renaming over an existing entry.
    private def check_replaceable(source : FileType, path : String) : Nil
      existing = type?(path) || return
      if source.directory?
        raise SystemError.new(ErrorCode::NotDirectory) unless existing.directory?
        raise SystemError.new(ErrorCode::NotEmpty) unless @volume.provider.children(path).empty?
      elsif existing.directory?
        raise SystemError.new(ErrorCode::IsDirectory)
      end
    end
  end
end
