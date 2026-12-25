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

  # :nodoc:
  # Calls that take a path. Each checks rights, then acts through `FS::Paths`.
  #
  # As in other current runtimes, the rights a guest asks for when it opens a
  # file only decide whether it can read and write. The descriptor has all other
  # rights that the directory passes on.
  module Paths
    def path_create_directory(fd : UInt32, path : UInt32, path_len : UInt32) : Nil
      FS::Paths.mkdir(base(fd, Rights::PathCreateDirectory), memory.string(path, path_len))
    end

    def path_filestat_get(fd : UInt32, flags : UInt32, path : UInt32, path_len : UInt32, stat : UInt32) : Nil
      found = FS::Paths.stat(base(fd, Rights::PathFilestatGet), memory.string(path, path_len), follow?(flags))
      write_filestat(stat, found)
    end

    def path_filestat_set_times(fd : UInt32, flags : UInt32, path : UInt32, path_len : UInt32,
                                accessed : UInt64, modified : UInt64, fst_flags : UInt32) : Nil
      times = timestamps(accessed, modified, fst_flags)
      FS::Paths.set_times(base(fd, Rights::PathFilestatSetTimes), memory.string(path, path_len), follow?(flags), *times)
    end

    def path_link(old_fd : UInt32, old_flags : UInt32, old_path : UInt32, old_path_len : UInt32,
                  new_fd : UInt32, new_path : UInt32, new_path_len : UInt32) : Nil
      FS::Paths.link(
        base(old_fd, Rights::PathLinkSource), memory.string(old_path, old_path_len), follow?(old_flags),
        base(new_fd, Rights::PathLinkTarget), memory.string(new_path, new_path_len))
    end

    def path_open(fd : UInt32, dirflags : UInt32, path : UInt32, path_len : UInt32, oflags : UInt32,
                  rights_base : UInt64, rights_inheriting : UInt64, fdflags : UInt32, opened : UInt32) : Nil
      open_flags = flags(OpenFlags, oflags)
      flags = flags(DescriptorFlags, fdflags)
      wanted = Rights.new(rights_base & Rights::All.value)
      directory = directory(fd, rights_to_open(open_flags))
      raise CallError.new(Errno::NotPermitted) if writes?(wanted) && !directory.inheriting.covers?(Rights::FdWrite)
      rights = directory.inheriting
      rights &= ~Rights::READING unless reads?(wanted)
      rights &= ~Rights::WRITING unless writes?(wanted)

      node = FS::Paths.open(directory.directory, memory.string(path, path_len), follow?(dirflags), FS::Paths::OpenMode.new(
        read: reads?(wanted),
        write: writes?(wanted),
        create: open_flags.create?,
        exclusive: open_flags.exclusive?,
        truncate: open_flags.truncate?,
        directory: open_flags.directory?))
      descriptor = case node
                   in FS::Directory then DirectoryDescriptor.new(node, directory.inheriting, directory.inheriting)
                   in FS::File      then FileDescriptor.new(node, FileType.from(node.stat.type), rights, flags)
                   end
      memory.check(opened, 4)
      memory.write(opened, context.insert(descriptor))
    end

    # Writes as much of the link's target as fits, like POSIX.
    def path_readlink(fd : UInt32, path : UInt32, path_len : UInt32, buffer : UInt32, buffer_len : UInt32, used : UInt32) : Nil
      link = FS::Paths.readlink(base(fd, Rights::PathReadlink), memory.string(path, path_len))
      part = link.to_slice[0, Math.min(link.bytesize, buffer_len)]
      memory.write(buffer, part)
      memory.write(used, part.size.to_u32)
    end

    def path_remove_directory(fd : UInt32, path : UInt32, path_len : UInt32) : Nil
      FS::Paths.rmdir(base(fd, Rights::PathRemoveDirectory), memory.string(path, path_len))
    end

    def path_rename(old_fd : UInt32, old_path : UInt32, old_path_len : UInt32,
                    new_fd : UInt32, new_path : UInt32, new_path_len : UInt32) : Nil
      FS::Paths.rename(
        base(old_fd, Rights::PathRenameSource), memory.string(old_path, old_path_len),
        base(new_fd, Rights::PathRenameTarget), memory.string(new_path, new_path_len))
    end

    def path_symlink(old_path : UInt32, old_path_len : UInt32, fd : UInt32, new_path : UInt32, new_path_len : UInt32) : Nil
      link = memory.string(old_path, old_path_len)
      FS::Paths.symlink(link, base(fd, Rights::PathSymlink), memory.string(new_path, new_path_len))
    end

    def path_unlink_file(fd : UInt32, path : UInt32, path_len : UInt32) : Nil
      FS::Paths.unlink(base(fd, Rights::PathUnlinkFile), memory.string(path, path_len))
    end

    private def base(fd : UInt32, rights : Rights) : FS::Directory
      directory(fd, rights).directory
    end

    private def follow?(lookup_flags : UInt32) : Bool
      flags(LookupFlags, lookup_flags).symlink_follow?
    end

    private def rights_to_open(flags : OpenFlags) : Rights
      rights = Rights::PathOpen
      rights |= Rights::PathCreateFile if flags.create?
      rights |= Rights::PathFilestatSetSize if flags.truncate?
      rights
    end

    private def writes?(rights : Rights) : Bool
      rights.intersects?(Rights::WRITING)
    end

    # A file opened for nothing in particular can be read.
    private def reads?(rights : Rights) : Bool
      rights.intersects?(Rights::READING) || !writes?(rights)
    end
  end
end
