require "./path_resolver"

module Awsm::WASI::FS
  # :nodoc:
  # Operations on guest paths, each resolved beneath a base directory with
  # `PathResolver`. Together with `Directory` this is the only way from a string
  # to a file, for every WASI version.
  module Paths
    extend self

    # How `#open` treats the last component of a path.
    record OpenMode,
      read : Bool = true,
      write : Bool = false,
      create : Bool = false,
      exclusive : Bool = false,
      truncate : Bool = false,
      directory : Bool = false

    def stat(base : Directory, path : String, follow : Bool = false) : Metadata
      PathResolver.resolve(base, path, follow, &.stat)
    end

    def set_times(base : Directory, path : String, follow : Bool, accessed : Time | TimeUpdate, modified : Time | TimeUpdate) : Nil
      PathResolver.resolve(base, path, follow) do |target|
        target.stat if target.must_be_directory
        if name = target.name
          target.parent.set_times(name, accessed, modified)
        else
          target.parent.set_times(accessed, modified)
        end
      end
    end

    # Opens a file or directory. Opening a directory for reading as a file is
    # allowed and yields the directory.
    def open(base : Directory, path : String, follow : Bool, mode : OpenMode) : File | Directory
      raise SystemError.new(ErrorCode::Invalid) if mode.create && mode.directory
      # An exclusive create must fail on an existing link, not follow it.
      follow &&= !(mode.create && mode.exclusive)
      PathResolver.resolve(base, path, follow) { |target| open_target(target, mode).as(File | Directory) }
    end

    def mkdir(base : Directory, path : String) : Nil
      PathResolver.resolve(base, path, false) { |target| target.parent.mkdir(target.name!(ErrorCode::Exist)) }
    end

    def rmdir(base : Directory, path : String) : Nil
      PathResolver.resolve(base, path, false, slash_follows: false) do |target|
        target.parent.rmdir(target.name!)
      end
    end

    def unlink(base : Directory, path : String) : Nil
      PathResolver.resolve(base, path, false) do |target|
        target.stat if target.must_be_directory
        target.parent.unlink(target.name!(ErrorCode::IsDirectory))
      end
    end

    def readlink(base : Directory, path : String) : String
      PathResolver.resolve(base, path, false) do |target|
        target.stat if target.must_be_directory
        link = target.parent.readlink(target.name!)
        # An absolute target describes the host, not the sandbox.
        raise SystemError.new(ErrorCode::NotPermitted) if link.starts_with?('/')
        link
      end
    end

    # Creates a link to *link*, which may dangle but not be absolute, since only
    # the host could follow that.
    def symlink(link : String, base : Directory, path : String) : Nil
      raise SystemError.new(ErrorCode::NoEntry) if link.empty?
      PathResolver.validate(link)
      PathResolver.resolve(base, path, false) { |target| target.parent.symlink(link, new_name(target)) }
    end

    def link(base : Directory, path : String, follow : Bool, new_base : Directory, new_path : String) : Nil
      PathResolver.resolve(base, path, follow) do |source|
        directory = source.stat.type.directory?
        PathResolver.resolve(new_base, new_path, false) do |target|
          raise SystemError.new(ErrorCode::NotPermitted) if directory
          source.parent.link(source.name!, target.parent, new_name(target))
        end
      end
    end

    # Moves an entry. Links are never followed, not even with a trailing slash:
    # what they point to is not the entry that was named.
    def rename(base : Directory, path : String, new_base : Directory, new_path : String) : Nil
      PathResolver.resolve(base, path, false, slash_follows: false) do |source|
        type = source.stat.type
        PathResolver.resolve(new_base, new_path, false, slash_follows: false) do |target|
          raise SystemError.new(ErrorCode::NotDirectory) if target.must_be_directory && !type.directory?
          source.parent.rename(source.name!(ErrorCode::Busy), target.parent, target.name!(ErrorCode::Busy))
        end
      end
    end

    # The name for a new non-directory entry. A trailing slash can never name
    # one, so it reports what is wrong with the existing state instead.
    private def new_name(target : PathResolver::Target) : String
      if target.must_be_directory
        target.stat
        raise SystemError.new(ErrorCode::Exist)
      end
      target.name!(ErrorCode::Exist)
    end

    private def open_target(target : PathResolver::Target, mode : OpenMode) : File | Directory
      name = target.name
      return open_directory(target, mode) if name.nil? || target.must_be_directory || mode.directory
      begin
        target.parent.open_file(name, OpenOptions.new(mode.read, mode.write, mode.create, mode.exclusive, mode.truncate))
      rescue ex : SystemError
        raise ex unless ex.code.is_directory? && !mode.write
        open_directory(target, mode)
      end
    end

    private def open_directory(target : PathResolver::Target, mode : OpenMode) : Directory
      name = target.name
      if mode.create || mode.truncate
        target.stat if name
        raise SystemError.new(mode.exclusive ? ErrorCode::Exist : ErrorCode::IsDirectory)
      end
      raise SystemError.new(ErrorCode::IsDirectory) if mode.write
      name ? target.parent.open_directory(name) : target.parent.dup
    end
  end
end
