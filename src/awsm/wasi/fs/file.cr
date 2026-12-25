require "./types"
require "../system_error"

module Awsm::WASI::FS
  # An open file, addressed by explicit offsets so that concurrent users never
  # share a hidden cursor. Failures raise `SystemError`.
  abstract class File
    # Reads into *buffer* at *offset* and returns the byte count, 0 at end of file.
    abstract def pread(buffer : Bytes, offset : UInt64) : Int32

    # Writes at *offset*, extending the file if needed, and returns the byte count.
    abstract def pwrite(buffer : Bytes, offset : UInt64) : Int32

    # Atomically writes at the end of the file and returns the byte count.
    abstract def append(buffer : Bytes) : Int32

    # What is known about the file.
    abstract def stat : Metadata

    # Truncates or zero-extends the file.
    abstract def size=(size : UInt64)

    # Flushes to stable storage; *data_only* skips metadata not needed to read it back.
    abstract def sync(data_only : Bool = false) : Nil

    # Changes the timestamps.
    abstract def set_times(accessed : Time | TimeUpdate, modified : Time | TimeUpdate) : Nil

    abstract def close : Nil

    # Reserves storage for the range, growing the file to cover it.
    # Raises `ErrorCode::Unsupported` when the backend cannot reserve storage.
    def allocate(offset : UInt64, length : UInt64) : Nil
      raise SystemError.new(ErrorCode::Unsupported)
    end

    # Rejects offsets the host cannot represent.
    protected def host_offset(offset : UInt64, length : Int = 0) : Int64
      if offset > Int64::MAX || Int64::MAX - offset.to_i64 < length
        raise SystemError.new(ErrorCode::Invalid, "offset out of range")
      end
      offset.to_i64
    end
  end
end
