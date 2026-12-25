require "./system_socket"
require "../system_error"

module Awsm::WASI::Sockets
  # :nodoc:
  # What a TCP socket does before it is connected or listening, on some network.
  abstract class TCPBackend
    # The backend for a socket on *network*. Networks other than the plain
    # operating system, which includes filtered ones, are only used through vsock.
    def self.for(network : VSock::TCP::Network, family : ::Socket::Family) : TCPBackend
      if network.provider.class == VSock::TCP::Providers::System
        SystemTCPBackend.new(family)
      else
        VSockTCPBackend.new(network, family)
      end
    end

    abstract def bind(address : ::Socket::IPAddress) : Nil
    abstract def local_address : ::Socket::IPAddress
    abstract def listen(backlog : Int32) : VSock::TCP::Server
    abstract def connect(address : ::Socket::IPAddress) : VSock::TCP::Socket
    abstract def hop_limit=(value : Int32)
    abstract def close : Nil
  end

  # :nodoc:
  class SystemTCPBackend < TCPBackend
    def initialize(family : ::Socket::Family)
      @socket = SystemTCPSocket.new(family)
      @socket.reuse_address = true
      @socket.forbid_dual_stack
    end

    def bind(address : ::Socket::IPAddress) : Nil
      @socket.bind(address)
    end

    def local_address : ::Socket::IPAddress
      @socket.local_address
    end

    def listen(backlog : Int32) : VSock::TCP::Server
      @socket.listen(backlog)
      SystemTCPSocket::Listener.new(@socket)
    end

    def connect(address : ::Socket::IPAddress) : VSock::TCP::Socket
      @socket.connect(address)
      SystemTCPSocket::Connection.new(@socket)
    end

    def hop_limit=(value : Int32)
      @socket.hop_limit = value
    end

    def close : Nil
      @socket.close
    end
  end

  # :nodoc:
  class VSockTCPBackend < TCPBackend
    @server : VSock::TCP::Server?
    @client : VSock::TCP::Socket?

    def initialize(@network : VSock::TCP::Network, @family : ::Socket::Family)
    end

    # vsock binds and listens in one step.
    def bind(address : ::Socket::IPAddress) : Nil
      @server = @network.server.new(@family).tap(&.bind(address))
    end

    def local_address : ::Socket::IPAddress
      @server.try(&.local_address) || raise SystemError.new(ErrorCode::Invalid, "not bound")
    end

    def listen(backlog : Int32) : VSock::TCP::Server
      @server || raise SystemError.new(ErrorCode::Invalid, "not bound")
    end

    # Whether a bound socket listens or connects is only known now, but not when it
    # is bound. Raises `NotImplementedError` if a provider cannot bind clients.
    def connect(address : ::Socket::IPAddress) : VSock::TCP::Socket
      client = @client = @network.socket.new(@family)
      if server = @server
        source = server.local_address
        server.close
        client.bind(source)
      end
      client.connect(address)
      client
    end

    # Networks without packets have no hops.
    def hop_limit=(value : Int32)
    end

    def close : Nil
      @server.try(&.close)
      @client.try(&.close)
    end
  end
end
