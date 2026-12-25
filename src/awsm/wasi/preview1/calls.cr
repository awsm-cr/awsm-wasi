require "../fs/paths"
require "./context"
require "./guest_memory"
require "./calls/environment"
require "./calls/clock"
require "./calls/descriptors"
require "./calls/paths"
require "./calls/poll"
require "./calls/process"
require "./calls/sockets"

module Awsm::WASI::Preview1
  # Binary layout variants of the preview1 interface.
  enum Snapshot
    # `wasi_unstable`: older struct layouts and `whence` numbering.
    Unstable
    # `wasi_snapshot_preview1`.
    Preview1
  end

  # :nodoc:
  # One system call in progress. Every public method of the included modules is
  # a WASI function: its parameter types define the core signature and
  # `Linker` registers it. Methods return normally for `success` and raise
  # `CallError` or `SystemError` for any other errno.
  struct Calls
    include Environment
    include Clock
    include Descriptors
    include Paths
    include Poll
    include Process
    include Sockets

    protected getter context : Context
    protected getter memory : GuestMemory
    protected getter snapshot : Snapshot

    def initialize(@context : Context, @memory : GuestMemory, @snapshot : Snapshot)
    end

    # The descriptor *number* as a *type*, holding all of *rights*.
    protected def descriptor(number : UInt32, type : T.class, rights : Rights, wrong_type : Errno) : T forall T
      descriptor = context.descriptor(number)
      raise CallError.new(wrong_type) unless descriptor.is_a?(T)
      require_rights(descriptor, rights)
      descriptor
    end

    protected def require_rights(descriptor : Descriptor, rights : Rights) : Nil
      missing = rights & ~descriptor.rights
      raise CallError.new(missing.errno) unless missing.none?
    end

    # Decodes a flags argument, rejecting undefined bits.
    protected def flags(type : T.class, value : UInt32) : T forall T
      raise CallError.new(Errno::Invalid) if value & ~T::All.value.to_u32 != 0
      T.new(typeof(T::All.value).new(value))
    end
  end
end
