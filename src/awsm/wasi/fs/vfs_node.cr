require "sync/rw_lock"

module Awsm::WASI::FS
  # :nodoc:
  # The single vfs handle behind every guest descriptor for one file.
  # Counts are guarded by the volume's lock, the handle by the node's own.
  class VFSNode
    # Path the content is stored under; nil once unlinked.
    property path : String?
    @io : ::IO?
    @writable = false
    @users = 0
    @dirty = false
    @last_metadata : Metadata
    # Bytes of the volume's `VFSVolume#keep` that the content takes.
    @kept = 0_u64

    def initialize(@volume : VFSVolume, path : String)
      @path = path
      @lock = Sync::RWLock.new
      @last_metadata = Metadata.new(FileType::RegularFile, 0_u64)
    end

    def unused? : Bool
      @users == 0
    end

    def retain(writable : Bool) : Nil
      @lock.write do
        @last_metadata = refresh_metadata
        if @io.nil? || (writable && !@writable)
          store
          @io.try(&.close)
          @io = nil
          @writable ||= writable
          open
        end
      end
      @users += 1
    end

    # Drops one user; returns true when it was the last.
    def release : Bool
      @users -= 1
      return false if @users > 0
      @lock.write do
        @io.try(&.close)
        @io = nil
        keep(0_u64)
      end
      true
    end

    # Detaches the content from its path, which the block removes.
    #
    # Handles of real files and of files in memory stay with their file. Those that
    # buffer would re-create the path when flushed or closed, so their content moves
    # into memory of the volume. Without room for it nothing happens.
    def unlink(& : ->) : Nil
      @lock.write do
        io = @io
        content = private_copy(io) unless io.nil? || io.is_a?(::File | ::VFS::MemoryHandle)
        begin
          yield
        rescue ex
          keep(0_u64)
          raise ex
        end
        @last_metadata = @last_metadata.copy_with(links: 0_u64)
        @path = nil
        @io = content if content
      end
    end

    private def private_copy(io : ::IO) : ::IO::Memory
      size = size_of(io)
      keep(size)
      content = ::IO::Memory.new(size.to_i32)
      io.seek(0)
      ::IO.copy(io, content, size)
      content
    end

    # Accounts for content that is in memory of the volume.
    private def keep(size : UInt64) : Nil
      @volume.keep(size, instead_of: @kept)
      @kept = size
    end

    # Closes the handle around a rename. Whoever uses the file waits until
    # `#resume`, which must follow even if this raises.
    def suspend : Nil
      @lock.lock_write
      @io.try(&.close)
    ensure
      @io = nil
      @dirty = false
    end

    # Reopens the handle, at the path the file has now.
    def resume : Nil
      open
    ensure
      @lock.unlock_write
    end

    def read(buffer : Bytes, offset : UInt64) : Int32
      with_io do |io|
        next 0 if offset >= size_of(io)
        io.seek(offset.to_i64)
        io.read(buffer)
      end
    end

    # Writes at *offset*, or at the end of the file when it is nil.
    def write(buffer : Bytes, offset : UInt64?) : Int32
      with_io do |io|
        size = size_of(io)
        start = offset || size
        check_size(start, buffer.size)
        keep(Math.max(size, start + buffer.size)) if io.is_a?(::IO::Memory) && @path.nil?
        truncate(io, start) if start > size
        io.seek(start.to_i64)
        io.write(buffer)
        @dirty = true
        buffer.size
      end
    end

    def size=(size : UInt64)
      check_size(size, 0)
      with_io do |io|
        keep(size) if io.is_a?(::IO::Memory) && @path.nil?
        truncate(io, size)
        @dirty = true
      end
    end

    def size : UInt64
      with_io { |io| size_of(io) }
    end

    def sync : Nil
      @lock.write { SystemError.translate { store } }
    end

    def metadata : Metadata
      size = self.size
      found = @lock.write { SystemError.translate { refresh_metadata } }
      found.copy_with(size: size)
    end

    private def refresh_metadata : Metadata
      path = @path || return @last_metadata
      info = @volume.provider.info(path, follow_symlinks: false)
      Metadata.new(VFSVolume.file_type(info.type), info.size.to_u64!, 1_u64,
        info.inode || path.hash, @volume.device, nil, info.modification_time, nil)
    end

    private def open : Nil
      path = @path || raise SystemError.new(ErrorCode::NoEntry)
      @io = @volume.provider.open(path, @writable ? "r+" : "r")
    end

    # Pushes pending writes to the provider.
    private def store : Nil
      return unless @dirty
      @io.try(&.flush)
      @dirty = false
    end

    private def with_io(& : ::IO -> T) : T forall T
      @lock.write do
        io = @io || raise SystemError.new(ErrorCode::BadDescriptor)
        SystemError.translate { yield io }
      end
    end

    private def size_of(io : ::IO) : UInt64
      io.seek(0, ::IO::Seek::End)
      io.pos.to_u64
    end

    private def check_size(start : UInt64, length : Int32) : Nil
      limit = @volume.max_file_size
      if start > limit || limit - start < length
        raise SystemError.new(ErrorCode::FileTooLarge)
      end
    end

    private def truncate(io : ::IO, size : UInt64) : Nil
      if io.is_a?(::IO::Memory)
        content = Bytes.new(size)
        kept = Math.min(io.size, content.size)
        content.copy_from(io.to_slice[0, kept])
        io.clear
        io.write(content)
      elsif io.responds_to?(:truncate)
        io.flush
        io.truncate(size.to_i64)
      else
        raise SystemError.new(ErrorCode::Unsupported)
      end
    end
  end
end
