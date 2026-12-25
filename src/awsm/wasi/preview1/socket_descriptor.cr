require "./descriptor"
require "../sockets/tcp_acceptor"

module Awsm::WASI::Preview1
  # :nodoc:
  # A listening socket granted by the host.
  class ListenerDescriptor < Descriptor
    def initialize(server : VSock::TCP::Server)
      @acceptor = TCPAcceptor.new(server)
      super(Rights::LISTENER, Rights::CONNECTION)
    end

    def type : FileType
      FileType::SocketStream
    end

    # Waits for a connection, or fails with `Again` when non-blocking.
    def accept(flags : DescriptorFlags) : ConnectionDescriptor
      socket = self.flags.nonblock? ? @acceptor.try_take : @acceptor.take
      raise CallError.new(Errno::Again) unless socket
      ConnectionDescriptor.new(socket, inheriting, flags)
    end

    def readable : Pollable
      @acceptor
    end

    def close : Nil
      @acceptor.close
    end
  end

  # :nodoc:
  # An accepted TCP connection.
  class ConnectionDescriptor < Descriptor
    def initialize(@socket : VSock::TCP::Socket, rights : Rights, flags : DescriptorFlags)
      @source = InputSource.new(@socket)
      @write_closed = false
      @write_lock = Sync::RWLock.new
      super(rights & Rights::CONNECTION, Rights::None, flags)
    end

    def type : FileType
      FileType::SocketStream
    end

    def read(buffer : Bytes) : Int32
      receive(buffer, peek: false, wait_all: false)
    end

    # Fills *buffer* completely with *wait_all*, unless the peer closes first.
    def receive(buffer : Bytes, peek : Bool, wait_all : Bool) : Int32
      if flags.nonblock?
        return @source.try_read(buffer, peek) || raise CallError.new(Errno::Again)
      end
      total = @source.read(buffer, peek)
      # Peeked bytes stay queued, so asking again would only repeat them.
      while wait_all && !peek && total < buffer.size
        count = @source.read(buffer + total)
        break if count == 0
        total += count
      end
      total
    end

    def write(bytes : Bytes) : Int32
      raise CallError.new(Errno::Pipe) if @write_closed
      @write_lock.write do
        @socket.write(bytes)
        @socket.flush
      end
      bytes.size
    end

    def shutdown(read : Bool, write : Bool) : Nil
      if read
        @source.close
        @socket.close_read
      end
      if write
        @write_closed = true
        @socket.close_write
      end
    end

    def readable : Pollable
      @source
    end

    def readable_bytes : UInt64
      @source.available.to_u64
    end

    def writable : Pollable
      ReadyPollable.new
    end

    def close : Nil
      @source.close
      @socket.close
    end
  end
end
