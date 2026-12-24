require "./file"

module Awsm::WASI::FS
  # Capability to one directory. Every operation takes a single *name* inside
  # it: never a path, `.` or `..`. No operation follows symbolic links, so a
  # `Directory` can only ever reach its own entries. `PathResolver` builds
  # multi-component lookup on top of this.
  abstract class Directory
    abstract def stat : Metadata
    abstract def stat(name : String) : Metadata

    # Opens a subdirectory. Raises `NotDirectory` or `Loop` for anything else.
    abstract def open_directory(name : String) : Directory

    # Opens a regular file (or other non-directory object). Raises `Loop` when
    # *name* is a symbolic link and `IsDirectory` when it is a directory.
    abstract def open_file(name : String, options : OpenOptions) : File

    # Returns an independent capability to the same directory.
    abstract def dup : Directory

    abstract def entries : Array(Entry)
    abstract def readlink(name : String) : String
    abstract def symlink(target : String, name : String) : Nil
    abstract def mkdir(name : String) : Nil
    abstract def rmdir(name : String) : Nil
    abstract def unlink(name : String) : Nil

    # Moves *name* into *target* as *new_name*. Directories of different
    # backends raise `CrossDevice`.
    abstract def rename(name : String, target : Directory, new_name : String) : Nil

    # Hard-links *name* (itself, even when it is a symbolic link) into *target*.
    abstract def link(name : String, target : Directory, new_name : String) : Nil

    abstract def set_times(accessed : Time | TimeUpdate, modified : Time | TimeUpdate) : Nil
    abstract def set_times(name : String, accessed : Time | TimeUpdate, modified : Time | TimeUpdate) : Nil

    abstract def sync(data_only : Bool = false) : Nil
    abstract def close : Nil

    # Enforces the single-component contract that containment rests on.
    protected def check_name(name : String) : Nil
      if name.empty? || name == "." || name == ".." || name.includes?('/') || name.to_slice.includes?(0_u8)
        raise SystemError.new(ErrorCode::Invalid, "not a single path component")
      end
    end

    protected def cross_device! : NoReturn
      raise SystemError.new(ErrorCode::CrossDevice)
    end
  end
end
