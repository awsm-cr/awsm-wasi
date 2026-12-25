require "./vfs_volume"
require "./vfs_node"

module Awsm::WASI::FS
  # :nodoc:
  # A file stored in a vfs filesystem.
  class VFSFile < File
    @closed = Atomic(Bool).new(false)

    # :nodoc:
    def initialize(@volume : VFSVolume, @node : VFSNode, @readable : Bool, @writable : Bool)
    end

    def pread(buffer : Bytes, offset : UInt64) : Int32
      host_offset(offset)
      open_node(@readable).read(buffer, offset)
    end

    def pwrite(buffer : Bytes, offset : UInt64) : Int32
      host_offset(offset, buffer.size)
      open_node(@writable).write(buffer, offset)
    end

    def append(buffer : Bytes) : Int32
      open_node(@writable).write(buffer, nil)
    end

    def size=(size : UInt64)
      host_offset(size)
      open_node(@writable).size = size
    end

    def stat : Metadata
      open_node.metadata
    end

    def sync(data_only : Bool = false) : Nil
      open_node.sync
    end

    def set_times(accessed : Time | TimeUpdate, modified : Time | TimeUpdate) : Nil
      node = open_node
      node.sync
      @volume.exclusive do
        path = node.path || raise SystemError.new(ErrorCode::Unsupported)
        @volume.set_times(path, accessed, modified)
      end
    end

    def close : Nil
      return if @closed.swap(true)
      @volume.release(@node)
    end

    private def open_node(allowed : Bool = true) : VFSNode
      raise SystemError.new(ErrorCode::BadDescriptor) if @closed.get || !allowed
      @node
    end
  end
end
