require "./system_socket"
require "../system_error"

module Awsm::WASI::Sockets
  # :nodoc:
  # A bound UDP socket on some network.
  abstract class UDPBackend
    # Binds a socket on *network*. Networks other than the plain operating
    # system, which includes filtered ones, are only used through vsock.
    def self.open(network : VSock::UDP::Network, address : ::Socket::IPAddress) : UDPBackend
      if network.provider.class == VSock::UDP::Providers::System
        SystemUDPBackend.new(address)
      else
        VSockUDPBackend.new(network, address)
      end
    end

    # Makes *address* the peer. Whether others are ignored is up to the caller.
    abstract def connect(address : ::Socket::IPAddress) : Nil
    abstract def disconnect : Nil
    abstract def local_address : ::Socket::IPAddress

    # *address* must be the peer if there is one.
    abstract def send(data : Bytes, address : ::Socket::IPAddress) : Nil
    abstract def receive(buffer : Bytes) : {Int32, ::Socket::IPAddress}
    abstract def hop_limit=(value : Int32)
    abstract def set_buffers(receive : Int32, send : Int32) : Nil
    abstract def close : Nil
  end

  # :nodoc:
  class SystemUDPBackend < UDPBackend
    def initialize(@bound : ::Socket::IPAddress)
      address = @bound
      @socket = SystemUDPSocket.new(address.family)
      @connected = false
      begin
        @socket.forbid_dual_stack
        @socket.bind(address)
      rescue ex
        @socket.close
        raise ex
      end
    end

    # The peer may change, for which some systems want the old one gone.
    def connect(address : ::Socket::IPAddress) : Nil
      disconnect if @connected
      @socket.connect(address)
      @connected = true
    end

    # The socket stays bound, but Linux gives up a port that it chose itself.
    def disconnect : Nil
      port = local_address.port
      @socket.disconnect
      @connected = false
      @socket.bind(::Socket::IPAddress.new(@bound.address, port)) if local_address.port == 0
    end

    def local_address : ::Socket::IPAddress
      @socket.current_address
    end

    def send(data : Bytes, address : ::Socket::IPAddress) : Nil
      @connected ? @socket.send(data) : @socket.send(data, address)
    end

    def receive(buffer : Bytes) : {Int32, ::Socket::IPAddress}
      @socket.receive(buffer)
    end

    def hop_limit=(value : Int32)
      @socket.hop_limit = value
    end

    def set_buffers(receive : Int32, send : Int32) : Nil
      @socket.recv_buffer_size = receive
      @socket.send_buffer_size = send
    end

    def close : Nil
      @socket.close
    end
  end

  # :nodoc:
  class VSockUDPBackend < UDPBackend
    def initialize(network : VSock::UDP::Network, address : ::Socket::IPAddress)
      @socket = network.socket.new(address.family)
      @socket.bind(address)
    end

    def connect(address : ::Socket::IPAddress) : Nil
    end

    def disconnect : Nil
    end

    def local_address : ::Socket::IPAddress
      @socket.local_address
    end

    def send(data : Bytes, address : ::Socket::IPAddress) : Nil
      @socket.send(data, to: address)
    end

    def receive(buffer : Bytes) : {Int32, ::Socket::IPAddress}
      @socket.receive(buffer)
    end

    # Networks without packets have no hops.
    def hop_limit=(value : Int32)
    end

    def set_buffers(receive : Int32, send : Int32) : Nil
      @socket.recv_buffer_size = receive
      @socket.send_buffer_size = send
    end

    def close : Nil
      @socket.close
    end
  end
end
