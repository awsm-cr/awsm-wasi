module Awsm::WASI::Preview1
  # The `lookupflags`, in ABI order.
  @[Flags]
  enum LookupFlags : UInt32
    SymlinkFollow
  end

  # The `oflags` of `path_open`, in ABI order.
  @[Flags]
  enum OpenFlags : UInt16
    Create
    Directory
    Exclusive
    Truncate
  end

  # Calls that take a path. Each resolves it beneath its directory descriptor
  # with `FS::PathResolver`; there is no other way from a string to a file.
  # :nodoc:
  module Paths
    def path_create_directory(fd : UInt32, path : UInt32, path_len : UInt32) : Nil
      resolve(fd, Rights::PathCreateDirectory, path, path_len) do |target|
        target.parent.mkdir(target.name!(ErrorCode::Exist))
      end
    end

    def path_filestat_get(fd : UInt32, flags : UInt32, path : UInt32, path_len : UInt32, stat : UInt32) : Nil
      resolve(fd, Rights::PathFilestatGet, path, path_len, follow?(flags)) do |target|
        write_filestat(stat, target.stat)
      end
    end

    def path_filestat_set_times(fd : UInt32, flags : UInt32, path : UInt32, path_len : UInt32,
                                accessed : UInt64, modified : UInt64, fst_flags : UInt32) : Nil
      times = timestamps(accessed, modified, fst_flags)
      resolve(fd, Rights::PathFilestatSetTimes, path, path_len, follow?(flags)) do |target|
        target.stat if target.must_be_directory
        if name = target.name
          target.parent.set_times(name, *times)
        else
          target.parent.set_times(*times)
        end
      end
    end

    def path_link(old_fd : UInt32, old_flags : UInt32, old_path : UInt32, old_path_len : UInt32,
                  new_fd : UInt32, new_path : UInt32, new_path_len : UInt32) : Nil
      resolve(old_fd, Rights::PathLinkSource, old_path, old_path_len, follow?(old_flags)) do |source|
        raise CallError.new(Errno::NotPermitted) if source.stat.type.directory?
        resolve(new_fd, Rights::PathLinkTarget, new_path, new_path_len) do |target|
          source.parent.link(source.name!, target.parent, new_name(target))
        end
      end
    end

    def path_open(fd : UInt32, dirflags : UInt32, path : UInt32, path_len : UInt32, oflags : UInt32,
                  rights_base : UInt64, rights_inheriting : UInt64, fdflags : UInt32, opened : UInt32) : Nil
      open_flags = flags(OpenFlags, oflags)
      flags = flags(DescriptorFlags, fdflags)
      rights = Rights.new(rights_base & Rights::All.value)
      inheriting = Rights.new(rights_inheriting & Rights::All.value)
      raise CallError.new(Errno::Invalid) if open_flags.create? && open_flags.directory?

      directory = directory(fd, rights_to_open(open_flags))
      raise CallError.new(Errno::NotCapable) unless directory.inheriting.covers?(rights | inheriting)
      # An exclusive create must fail on an existing link, not follow it.
      follow = follow?(dirflags) && !(open_flags.create? && open_flags.exclusive?)
      descriptor = FS::PathResolver.resolve(directory.directory, memory.string(path, path_len), follow) do |target|
        open_target(target, open_flags, rights, inheriting, flags)
      end
      memory.check(opened, 4)
      memory.write(opened, context.insert(descriptor))
    end

    # Writes as much of the link's target as fits, like POSIX.
    def path_readlink(fd : UInt32, path : UInt32, path_len : UInt32, buffer : UInt32, buffer_len : UInt32, used : UInt32) : Nil
      resolve(fd, Rights::PathReadlink, path, path_len) do |target|
        target.stat if target.must_be_directory
        link = target.parent.readlink(target.name!)
        # An absolute target describes the host, not the sandbox.
        raise CallError.new(Errno::NotPermitted) if link.starts_with?('/')
        part = link.to_slice[0, Math.min(link.bytesize, buffer_len)]
        memory.write(buffer, part)
        memory.write(used, part.size.to_u32)
      end
    end

    def path_remove_directory(fd : UInt32, path : UInt32, path_len : UInt32) : Nil
      resolve(fd, Rights::PathRemoveDirectory, path, path_len) do |target|
        target.stat if target.must_be_directory
        target.parent.rmdir(target.name!)
      end
    end

    def path_rename(old_fd : UInt32, old_path : UInt32, old_path_len : UInt32,
                    new_fd : UInt32, new_path : UInt32, new_path_len : UInt32) : Nil
      resolve(old_fd, Rights::PathRenameSource, old_path, old_path_len) do |source|
        type = source.stat.type
        resolve(new_fd, Rights::PathRenameTarget, new_path, new_path_len) do |target|
          raise CallError.new(Errno::NotDirectory) if target.must_be_directory && !type.directory?
          source.parent.rename(source.name!(ErrorCode::Busy), target.parent, target.name!(ErrorCode::Busy))
        end
      end
    end

    def path_symlink(old_path : UInt32, old_path_len : UInt32, fd : UInt32, new_path : UInt32, new_path_len : UInt32) : Nil
      link = memory.string(old_path, old_path_len)
      raise CallError.new(Errno::NoEntry) if link.empty?
      # Also refuses absolute targets, which only the host could follow.
      FS::PathResolver.validate(link)
      resolve(fd, Rights::PathSymlink, new_path, new_path_len) do |target|
        target.parent.symlink(link, new_name(target))
      end
    end

    def path_unlink_file(fd : UInt32, path : UInt32, path_len : UInt32) : Nil
      resolve(fd, Rights::PathUnlinkFile, path, path_len) do |target|
        target.stat if target.must_be_directory
        target.parent.unlink(target.name!(ErrorCode::IsDirectory))
      end
    end

    private def resolve(fd : UInt32, rights : Rights, path : UInt32, length : UInt32, follow : Bool = false, & : FS::PathResolver::Target ->) : Nil
      base = directory(fd, rights).directory
      FS::PathResolver.resolve(base, memory.string(path, length), follow) { |target| yield target }
    end

    private def follow?(lookup_flags : UInt32) : Bool
      flags(LookupFlags, lookup_flags).symlink_follow?
    end

    # The name for a new non-directory entry. A trailing slash can never name
    # one, so it reports what is wrong with the existing state instead.
    private def new_name(target : FS::PathResolver::Target) : String
      if target.must_be_directory
        target.stat
        raise CallError.new(Errno::Exist)
      end
      target.name!(ErrorCode::Exist)
    end

    private def rights_to_open(flags : OpenFlags) : Rights
      rights = Rights::PathOpen
      rights |= Rights::PathCreateFile if flags.create?
      rights |= Rights::PathFilestatSetSize if flags.truncate?
      rights
    end

    private def open_target(target : FS::PathResolver::Target, open_flags : OpenFlags, rights : Rights,
                            inheriting : Rights, flags : DescriptorFlags) : Descriptor
      name = target.name
      if name.nil? || target.must_be_directory || open_flags.directory?
        return open_directory(target, open_flags, rights, inheriting)
      end
      options = FS::OpenOptions.new(
        read: rights.fd_read? || !writes?(rights),
        write: writes?(rights),
        create: open_flags.create?,
        exclusive: open_flags.exclusive?,
        truncate: open_flags.truncate?)
      begin
        file = target.parent.open_file(name, options)
      rescue ex : SystemError
        # Without write access, opening a directory as a file is allowed.
        raise ex unless ex.code.is_directory? && !rights.fd_write?
        return open_directory(target, open_flags, rights, inheriting)
      end
      FileDescriptor.new(file, FileType.from(file.stat.type), rights, flags)
    end

    private def open_directory(target : FS::PathResolver::Target, open_flags : OpenFlags, rights : Rights, inheriting : Rights) : Descriptor
      name = target.name
      if open_flags.create? || open_flags.truncate?
        target.stat if name
        raise CallError.new(open_flags.exclusive? ? Errno::Exist : Errno::IsDirectory)
      end
      raise CallError.new(Errno::IsDirectory) if rights.fd_write?
      directory = name ? target.parent.open_directory(name) : target.parent.dup
      DirectoryDescriptor.new(directory, rights, inheriting)
    end

    # The rights whose operations need the host file opened for writing.
    private def writes?(rights : Rights) : Bool
      rights.fd_write? || rights.fd_allocate? || rights.fd_filestat_set_size?
    end
  end
end
