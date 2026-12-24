require "vsock"
require "../streams/prefetch"

module Awsm::WASI
  # Adds readiness and non-blocking accept to a listening socket.
  # :nodoc:
  class TCPAcceptor < Pollable
    getter server : VSock::TCP::Server
    @connections : Prefetch(VSock::TCP::Socket)

    delegate take, try_take, to: @connections

    def initialize(server : VSock::TCP::Server)
      @server = server
      @connections = Prefetch(VSock::TCP::Socket).new(-> { server.accept }, ->(socket : VSock::TCP::Socket) { socket.close })
    end

    def ready? : Bool
      @connections.ready?
    end

    def signal : Signal?
      @connections.signal
    end

    def close : Nil
      @connections.close
      @server.close
    end
  end
end
