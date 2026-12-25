module Awsm::WASI::Preview1
  # The `fstflags` of the timestamp-setting calls, in ABI order.
  @[Flags]
  enum TimestampFlags : UInt16
    Accessed
    AccessedNow
    Modified
    ModifiedNow
  end

  # :nodoc:
  module Descriptors
    private DIRENT_SIZE =    24
    private LAST_ADVICE = 5_u32

    def fd_advise(fd : UInt32, offset : UInt64, length : UInt64, advice : UInt32) : Nil
      # Advice is optional by definition; only the arguments need checking.
      file(fd, Rights::FdAdvise)
      raise CallError.new(Errno::Invalid) if advice > LAST_ADVICE || offset > Int64::MAX || length > Int64::MAX
    end

    def fd_allocate(fd : UInt32, offset : UInt64, length : UInt64) : Nil
      file(fd, Rights::FdAllocate).file.allocate(offset, length)
    end

    def fd_close(fd : UInt32) : Nil
      context.remove(fd).close
    end

    def fd_datasync(fd : UInt32) : Nil
      sync(fd, Rights::FdDatasync, data_only: true)
    end

    def fd_sync(fd : UInt32) : Nil
      sync(fd, Rights::FdSync, data_only: false)
    end

    def fd_fdstat_get(fd : UInt32, stat : UInt32) : Nil
      descriptor = context.descriptor(fd)
      memory.write(stat, Bytes.new(24))
      memory.write(stat, descriptor.type.value)
      memory.write(stat + 2, descriptor.flags.value)
      memory.write(stat + 8, descriptor.rights.value)
      memory.write(stat + 16, descriptor.inheriting.value)
    end

    def fd_fdstat_set_flags(fd : UInt32, flags : UInt32) : Nil
      descriptor = context.descriptor(fd)
      require_rights(descriptor, Rights::FdFdstatSetFlags)
      descriptor.flags = flags(DescriptorFlags, flags)
    end

    # Rights can only ever be dropped.
    def fd_fdstat_set_rights(fd : UInt32, base : UInt64, inheriting : UInt64) : Nil
      descriptor = context.descriptor(fd)
      if (base & ~descriptor.rights.value) != 0 || (inheriting & ~descriptor.inheriting.value) != 0
        raise CallError.new(Errno::NotCapable)
      end
      descriptor.rights = Rights.new(base)
      descriptor.inheriting = Rights.new(inheriting)
    end

    def fd_filestat_get(fd : UInt32, stat : UInt32) : Nil
      descriptor = context.descriptor(fd)
      require_rights(descriptor, Rights::FdFilestatGet)
      write_filestat(stat, descriptor.stat, descriptor.type)
    end

    def fd_filestat_set_size(fd : UInt32, size : UInt64) : Nil
      file(fd, Rights::FdFilestatSetSize).file.size = size
    end

    def fd_filestat_set_times(fd : UInt32, accessed : UInt64, modified : UInt64, flags : UInt32) : Nil
      times = timestamps(accessed, modified, flags)
      descriptor = context.descriptor(fd)
      require_rights(descriptor, Rights::FdFilestatSetTimes)
      case descriptor
      when FileDescriptor      then descriptor.file.set_times(*times)
      when DirectoryDescriptor then descriptor.directory.set_times(*times)
      else                          raise CallError.new(Errno::BadDescriptor)
      end
    end

    def fd_pread(fd : UInt32, iovs : UInt32, iovs_len : UInt32, offset : UInt64, nread : UInt32) : Nil
      file = file(fd, Rights::FdRead | Rights::FdSeek).file
      count = memory.scatter(iovs, iovs_len) { |buffer| file.pread(buffer, offset) }
      memory.write(nread, count)
    end

    def fd_pwrite(fd : UInt32, iovs : UInt32, iovs_len : UInt32, offset : UInt64, nwritten : UInt32) : Nil
      file = file(fd, Rights::FdWrite | Rights::FdSeek)
      memory.write(nwritten, file.pwrite(memory.gather(iovs, iovs_len), offset).to_u32)
    end

    def fd_read(fd : UInt32, iovs : UInt32, iovs_len : UInt32, nread : UInt32) : Nil
      descriptor = readable(fd, Rights::FdRead)
      memory.write(nread, memory.scatter(iovs, iovs_len) { |buffer| descriptor.read(buffer) })
    end

    def fd_write(fd : UInt32, iovs : UInt32, iovs_len : UInt32, nwritten : UInt32) : Nil
      descriptor = readable(fd, Rights::FdWrite)
      memory.write(nwritten, descriptor.write(memory.gather(iovs, iovs_len)).to_u32)
    end

    def fd_prestat_get(fd : UInt32, prestat : UInt32) : Nil
      name = preopen_name(fd)
      memory.check(prestat, 8)
      # Tag 0 is `preopentype::dir`, the only one defined.
      memory.write(prestat, 0_u32)
      memory.write(prestat + 4, name.bytesize.to_u32)
    end

    def fd_prestat_dir_name(fd : UInt32, path : UInt32, path_len : UInt32) : Nil
      name = preopen_name(fd)
      raise CallError.new(Errno::NameTooLong) if path_len < name.bytesize
      memory.write(path, name.to_slice)
    end

    # Fills the buffer with entries, cutting the last one short when it does
    # not fit: a full buffer tells the guest to ask again from there.
    def fd_readdir(fd : UInt32, buffer : UInt32, length : UInt32, cookie : UInt64, used : UInt32) : Nil
      directory = directory(fd, Rights::FdReaddir)
      memory.check(buffer, length)
      listing = directory.listing(cookie)
      room = length.to_u64
      address = buffer
      index = Math.min(cookie, listing.size.to_u64).to_i32
      while room > 0 && (entry = listing[index]?)
        index += 1
        record = encode_entry(entry, index.to_u64)
        part = record[0, Math.min(record.size.to_u64, room)]
        memory.write(address, part)
        address &+= part.size
        room -= part.size
      end
      memory.write(used, (length - room).to_u32)
    end

    def fd_renumber(fd : UInt32, to : UInt32) : Nil
      context.renumber(fd, to)
    end

    def fd_seek(fd : UInt32, offset : Int64, whence : UInt32, position : UInt32) : Nil
      # Asking for the current position needs no more than the right to tell.
      whence = whence(whence)
      file = seekable(fd)
      only_tells = whence.current? && offset == 0
      require_rights(file, only_tells && !file.rights.fd_seek? ? Rights::FdTell : Rights::FdSeek)
      memory.write(position, file.seek(offset, whence))
    end

    def fd_tell(fd : UInt32, position : UInt32) : Nil
      file = seekable(fd)
      require_rights(file, Rights::FdTell)
      memory.write(position, file.seek(0_i64, ::IO::Seek::Current))
    end

    protected def file(fd : UInt32, rights : Rights) : FileDescriptor
      descriptor(fd, FileDescriptor, rights, Errno::BadDescriptor)
    end

    protected def directory(fd : UInt32, rights : Rights) : DirectoryDescriptor
      descriptor(fd, DirectoryDescriptor, rights, Errno::NotDirectory)
    end

    protected def write_filestat(address : UInt32, stat : FS::Metadata, type : FileType = FileType.from(stat.type)) : Nil
      times = {stat.accessed, stat.modified, stat.changed}.map { |time| nanoseconds(time) }
      record = ::IO::Memory.new(64)
      format = ::IO::ByteFormat::LittleEndian
      record.write_bytes(stat.device, format)
      record.write_bytes(stat.inode, format)
      if snapshot.unstable?
        record.write_bytes(type.value.to_u32, format)
        record.write_bytes(Math.min(stat.links, UInt32::MAX).to_u32, format)
      else
        record.write_bytes(type.value.to_u64, format)
        record.write_bytes(stat.links, format)
      end
      record.write_bytes(stat.size, format)
      times.each { |time| record.write_bytes(time, format) }
      memory.write(address, record.to_slice)
    end

    protected def timestamps(accessed : UInt64, modified : UInt64, flags : UInt32) : {Time | FS::TimeUpdate, Time | FS::TimeUpdate}
      flags = flags(TimestampFlags, flags)
      {timestamp(accessed, flags.accessed?, flags.accessed_now?),
       timestamp(modified, flags.modified?, flags.modified_now?)}
    end

    private def timestamp(value : UInt64, set : Bool, now : Bool) : Time | FS::TimeUpdate
      raise CallError.new(Errno::Invalid) if set && now
      return FS::TimeUpdate::Now if now
      return FS::TimeUpdate::Keep unless set
      Time.unix_ns(value)
    end

    private def nanoseconds(time : Time?) : UInt64
      time ? time.to_unix_ns.clamp(0, UInt64::MAX).to_u64 : 0_u64
    end

    private def readable(fd : UInt32, rights : Rights) : Descriptor
      descriptor = context.descriptor(fd)
      require_rights(descriptor, rights)
      descriptor
    end

    private def seekable(fd : UInt32) : FileDescriptor
      descriptor = context.descriptor(fd)
      case descriptor
      when FileDescriptor      then descriptor
      when DirectoryDescriptor then raise CallError.new(Errno::BadDescriptor)
      else                          raise CallError.new(Errno::InvalidSeek)
      end
    end

    private def sync(fd : UInt32, rights : Rights, data_only : Bool) : Nil
      descriptor = context.descriptor(fd)
      case descriptor
      when FileDescriptor
        require_rights(descriptor, rights)
        descriptor.file.sync(data_only)
      when DirectoryDescriptor
        require_rights(descriptor, rights)
        descriptor.directory.sync(data_only)
      else
        raise CallError.new(Errno::Invalid)
      end
    end

    private def preopen_name(fd : UInt32) : String
      descriptor = context.descriptor(fd)
      name = descriptor.name if descriptor.is_a?(DirectoryDescriptor)
      name || raise CallError.new(Errno::BadDescriptor)
    end

    private def whence(value : UInt32) : ::IO::Seek
      order = snapshot.unstable? ? {::IO::Seek::Current, ::IO::Seek::End, ::IO::Seek::Set} : {::IO::Seek::Set, ::IO::Seek::Current, ::IO::Seek::End}
      order[value]? || raise CallError.new(Errno::Invalid)
    end

    private def encode_entry(entry : FS::Entry, next_cookie : UInt64) : Bytes
      record = Bytes.new(DIRENT_SIZE + entry.name.bytesize)
      format = ::IO::ByteFormat::LittleEndian
      format.encode(next_cookie, record)
      format.encode(entry.inode, record + 8)
      format.encode(entry.name.bytesize.to_u32, record + 16)
      record[20] = FileType.from(entry.type).value
      entry.name.to_slice.copy_to(record + DIRENT_SIZE)
      record
    end
  end
end
