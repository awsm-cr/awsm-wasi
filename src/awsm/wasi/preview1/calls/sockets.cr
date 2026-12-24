module Awsm::WASI::Preview1
  # :nodoc:
  module Sockets
    # `riflags` of `sock_recv`.
    private PEEK     = 1_u32
    private WAIT_ALL = 2_u32

    # `sdflags` of `sock_shutdown`.
    private SHUTDOWN_READ  = 1_u32
    private SHUTDOWN_WRITE = 2_u32

    # Added to preview1 late; `wasi_unstable` never had it.
    def sock_accept(fd : UInt32, flags : UInt32, accepted : UInt32) : Nil
      listener = descriptor(fd, ListenerDescriptor, Rights::SockAccept, Errno::NotSocket)
      memory.check(accepted, 4)
      memory.write(accepted, context.insert(listener.accept(flags(DescriptorFlags, flags))))
    end

    def sock_recv(fd : UInt32, iovs : UInt32, iovs_len : UInt32, ri_flags : UInt32, nread : UInt32, ro_flags : UInt32) : Nil
      raise CallError.new(Errno::Invalid) if ri_flags & ~(PEEK | WAIT_ALL) != 0
      connection = descriptor(fd, ConnectionDescriptor, Rights::FdRead, Errno::NotSocket)
      count = memory.scatter(iovs, iovs_len) do |buffer|
        connection.receive(buffer, peek: ri_flags & PEEK != 0, wait_all: ri_flags & WAIT_ALL != 0)
      end
      memory.write(nread, count)
      # The only defined output flag marks truncated datagrams; streams have none.
      memory.write(ro_flags, 0_u16)
    end

    def sock_send(fd : UInt32, iovs : UInt32, iovs_len : UInt32, si_flags : UInt32, nwritten : UInt32) : Nil
      raise CallError.new(Errno::Invalid) if si_flags != 0
      connection = descriptor(fd, ConnectionDescriptor, Rights::FdWrite, Errno::NotSocket)
      memory.write(nwritten, connection.write(memory.gather(iovs, iovs_len)).to_u32)
    end

    def sock_shutdown(fd : UInt32, how : UInt32) : Nil
      connection = descriptor(fd, ConnectionDescriptor, Rights::SockShutdown, Errno::NotSocket)
      raise CallError.new(Errno::Invalid) if how == 0 || how & ~(SHUTDOWN_READ | SHUTDOWN_WRITE) != 0
      connection.shutdown(read: how & SHUTDOWN_READ != 0, write: how & SHUTDOWN_WRITE != 0)
    end
  end
end
