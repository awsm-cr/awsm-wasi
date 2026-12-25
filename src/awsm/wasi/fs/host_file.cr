require "./file"
require "./host_handle"

module Awsm::WASI::FS
  # :nodoc:
  # A file on the host filesystem, reached through a `HostDirectory`.
  class HostFile < File
    # :nodoc:
    def initialize(@handle : HostHandle)
    end

    def pread(buffer : Bytes, offset : UInt64) : Int32
      position = host_offset(offset)
      @handle.use do |fd|
        retry_interrupted { LibC.pread(fd, buffer, buffer.size, position) }
      end
    end

    def pwrite(buffer : Bytes, offset : UInt64) : Int32
      position = host_offset(offset, buffer.size)
      @handle.use do |fd|
        retry_interrupted { LibAwsmAt.pwrite(fd, buffer, buffer.size, position) }
      end
    end

    def append(buffer : Bytes) : Int32
      @handle.exclusive do |fd|
        flags = HostHandle.check(LibC.fcntl(fd, LibC::F_GETFL))
        HostHandle.check(LibC.fcntl(fd, LibC::F_SETFL, flags | LibC::O_APPEND))
        begin
          retry_interrupted { LibC.write(fd, buffer, buffer.size) }
        ensure
          LibC.fcntl(fd, LibC::F_SETFL, flags)
        end
      end
    end

    def size=(size : UInt64)
      length = host_offset(size)
      @handle.use { |fd| HostHandle.check(LibC.ftruncate(fd, length)) }
    end

    # Linux only: macOS has no call that both reserves and extends.
    def allocate(offset : UInt64, length : UInt64) : Nil
      raise SystemError.new(ErrorCode::Invalid) if length == 0
      raise SystemError.new(ErrorCode::FileTooLarge) if length > Int64::MAX
      position = host_offset(offset, length.to_i64)
      {% if flag?(:linux) %}
        result = @handle.use { |fd| LibAwsmAt.posix_fallocate(fd, position, length.to_i64) }
        raise SystemError.from_errno(Errno.new(result)) unless result == 0
      {% else %}
        super
      {% end %}
    end

    def stat : Metadata
      @handle.stat
    end

    def sync(data_only : Bool = false) : Nil
      @handle.sync(data_only)
    end

    def set_times(accessed : Time | TimeUpdate, modified : Time | TimeUpdate) : Nil
      @handle.set_times(accessed, modified)
    end

    def close : Nil
      @handle.close
    end

    private def retry_interrupted(&) : Int32
      loop do
        count = yield
        return count.to_i32 unless count == -1
        raise SystemError.from_errno unless Errno.value.eintr?
      end
    end
  end
end
