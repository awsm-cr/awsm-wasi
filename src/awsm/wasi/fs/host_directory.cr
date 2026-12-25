require "./directory"
require "./host_file"

module Awsm::WASI::FS
  # A directory of the host filesystem, held open by descriptor.
  #
  # Every operation uses the `*at` system calls with a single component and
  # `O_NOFOLLOW`, so containment does not depend on path strings: renaming the
  # directory or swapping entries for symbolic links cannot redirect a guest.
  class HostDirectory < Directory
    # Opens *path*, which is trusted host input and may traverse symbolic links.
    def self.open(path : String) : HostDirectory
      fd = LibC.open(path.check_no_null_byte, OPEN_DIRECTORY)
      raise SystemError.from_errno if fd == -1
      new(HostHandle.new(fd))
    end

    private OPEN_DIRECTORY = LibC::O_RDONLY | LibAwsmAt::O_DIRECTORY | LibC::O_CLOEXEC

    protected getter handle : HostHandle

    protected def initialize(@handle : HostHandle)
    end

    # :inherit:
    def stat : Metadata
      @handle.stat
    end

    # :inherit:
    def stat(name : String) : Metadata
      at(name) do |fd|
        stat = uninitialized LibC::Stat
        HostHandle.check(LibAwsmAt.fstatat(fd, name, pointerof(stat), LibAwsmAt::AT_SYMLINK_NOFOLLOW))
        HostHandle.metadata(stat)
      end
    end

    # :inherit:
    def open_directory(name : String) : Directory
      HostDirectory.new(at(name) { |fd| open_at(fd, name, OPEN_DIRECTORY | LibC::O_NOFOLLOW) })
    end

    # :inherit:
    def open_file(name : String, options : OpenOptions) : File
      handle = at(name) { |fd| open_at(fd, name, open_flags(options)) }
      type = handle.stat.type
      if type.directory?
        handle.close
        raise SystemError.new(ErrorCode::IsDirectory)
      end
      HostFile.new(handle)
    end

    # :inherit:
    def dup : Directory
      HostDirectory.new(@handle.use { |fd| open_at(fd, ".", OPEN_DIRECTORY) })
    end

    # :inherit:
    def entries : Array(Entry)
      handle = @handle.use { |fd| HostHandle.check(LibAwsmAt.openat(fd, ".", OPEN_DIRECTORY)) }
      directory = LibAwsmAt.fdopendir(handle)
      if directory.null?
        error = SystemError.from_errno
        LibC.close(handle)
        raise error
      end
      begin
        read_entries(directory)
      ensure
        LibC.closedir(directory)
      end
    end

    # :inherit:
    def readlink(name : String) : String
      buffer = Bytes.new(PATH_BYTES)
      count = at(name) { |fd| HostHandle.check(LibAwsmAt.readlinkat(fd, name, buffer, buffer.size)) }
      raise SystemError.new(ErrorCode::NameTooLong) if count == buffer.size
      String.new(buffer[0, count])
    end

    # :inherit:
    def symlink(target : String, name : String) : Nil
      at(name) { |fd| HostHandle.check(LibAwsmAt.symlinkat(target.check_no_null_byte, fd, name)) }
    end

    # :inherit:
    def mkdir(name : String) : Nil
      at(name) { |fd| HostHandle.check(LibAwsmAt.mkdirat(fd, name, 0o777)) }
    end

    # :inherit:
    def rmdir(name : String) : Nil
      at(name) { |fd| HostHandle.check(LibAwsmAt.unlinkat(fd, name, LibAwsmAt::AT_REMOVEDIR)) }
    end

    # :inherit:
    def unlink(name : String) : Nil
      at(name) { |fd| HostHandle.check(LibAwsmAt.unlinkat(fd, name, 0)) }
    rescue ex : SystemError
      # macOS reports EPERM for directories where Linux reports EISDIR.
      raise ex unless ex.code.not_permitted? && stat(name).type.directory?
      raise SystemError.new(ErrorCode::IsDirectory)
    end

    # :inherit:
    def rename(name : String, target : Directory, new_name : String) : Nil
      pair(name, target, new_name) { |from, to| LibAwsmAt.renameat(from, name, to, new_name) }
    end

    # :inherit:
    def link(name : String, target : Directory, new_name : String) : Nil
      pair(name, target, new_name) { |from, to| LibAwsmAt.linkat(from, name, to, new_name, 0) }
    end

    # :inherit:
    def set_times(accessed : Time | TimeUpdate, modified : Time | TimeUpdate) : Nil
      @handle.set_times(accessed, modified)
    end

    # :inherit:
    def set_times(name : String, accessed : Time | TimeUpdate, modified : Time | TimeUpdate) : Nil
      times = HostHandle.timespecs(accessed, modified)
      at(name) { |fd| HostHandle.check(LibC.utimensat(fd, name, times, LibAwsmAt::AT_SYMLINK_NOFOLLOW)) }
    end

    # :inherit:
    def sync(data_only : Bool = false) : Nil
      @handle.sync(data_only)
    end

    def close : Nil
      @handle.close
    end

    private PATH_BYTES = 4097

    # `O_NONBLOCK` keeps opening a FIFO or device from blocking the scheduler
    # thread; it has no effect on regular files.
    private def open_flags(options : OpenOptions) : Int32
      flags = LibC::O_CLOEXEC | LibC::O_NOFOLLOW | LibC::O_NONBLOCK | LibAwsmAt::O_NOCTTY
      writable = options.write || options.truncate
      flags |= writable ? (options.read ? LibC::O_RDWR : LibC::O_WRONLY) : LibC::O_RDONLY
      flags |= LibC::O_CREAT if options.create
      flags |= LibC::O_EXCL if options.exclusive
      flags |= LibC::O_TRUNC if options.truncate
      flags
    end

    private def open_at(fd : LibC::Int, name : String, flags : Int32) : HostHandle
      HostHandle.new(HostHandle.check(LibAwsmAt.openat(fd, name, flags, 0o666)))
    end

    private def at(name : String, & : LibC::Int -> T) : T forall T
      check_name(name)
      @handle.use { |fd| yield fd }
    end

    private def pair(name : String, target : Directory, new_name : String, & : LibC::Int, LibC::Int -> LibC::Int) : Nil
      cross_device! unless target.is_a?(HostDirectory)
      check_name(name)
      check_name(new_name)
      return @handle.use { |fd| HostHandle.check(yield fd, fd) } if target.handle.same?(@handle)
      # Everyone has to lock handles in the same order. Otherwise two renames, each
      # with one of them, would wait forever as soon as others close both.
      if @handle.object_id < target.handle.object_id
        @handle.use { |from| target.handle.use { |to| HostHandle.check(yield from, to) } }
      else
        target.handle.use { |to| @handle.use { |from| HostHandle.check(yield from, to) } }
      end
    end

    private def read_entries(directory : LibC::DIR*) : Array(Entry)
      entries = [] of Entry
      loop do
        Errno.value = Errno::NONE
        entry = LibC.readdir(directory)
        if entry.null?
          raise SystemError.from_errno unless Errno.value.none?
          return entries
        end
        name = String.new(entry.value.d_name.to_unsafe)
        next if name == "." || name == ".."
        entries << Entry.new(name, entry_type(entry.value.d_type), entry.value.d_ino.to_u64!)
      end
    end

    private def entry_type(type : UInt8) : FileType
      case type
      when  1 then FileType::Fifo
      when  2 then FileType::CharacterDevice
      when  4 then FileType::Directory
      when  6 then FileType::BlockDevice
      when  8 then FileType::RegularFile
      when 10 then FileType::SymbolicLink
      when 12 then FileType::Socket
      else         FileType::Unknown
      end
    end
  end
end
