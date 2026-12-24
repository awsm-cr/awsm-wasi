require "vsock"
require "../streams/poll"
require "../system_error"

module Awsm::WASI
  # Adds readiness and non-blocking accept to a listening socket. One
  # connection is accepted ahead of the guest, and only once it asked.
  # :nodoc:
  class TCPAcceptor < Pollable
    getter signal : Signal = Signal.new
    getter server : VSock::TCP::Server

    def initialize(@server : VSock::TCP::Server)
      @lock = Sync::RWLock.new
      @pending = nil.as(VSock::TCP::Socket | SystemError | Nil)
      @accepting = false
      @closed = false
    end

    def ready? : Bool
      @lock.write do
        next true if @pending || @closed
        start
        false
      end
    end

    # Blocks until a connection arrives.
    def accept : VSock::TCP::Socket
      loop do
        signal.wait_until { ready? }
        if socket = try_accept
          return socket
        end
      end
    end

    # Returns a waiting connection or nil. Raises once closed.
    def try_accept : VSock::TCP::Socket?
      result = @lock.write do
        raise SystemError.new(ErrorCode::BadDescriptor) if @closed
        pending, @pending = @pending, nil
        start unless pending
        pending
      end
      raise result if result.is_a?(SystemError)
      result
    end

    def close : Nil
      pending = @lock.write do
        @closed = true
        waiting, @pending = @pending, nil
        waiting
      end
      pending.close if pending.is_a?(VSock::TCP::Socket)
      @server.close
      signal.notify
    end

    private def start : Nil
      return if @accepting
      @accepting = true
      spawn(name: "awsm-wasi-accept") { accept_one }
    end

    private def accept_one : Nil
      result = begin
        @server.accept
      rescue ex : ::IO::Error
        SystemError.wrap(ex)
      end
      abandoned = @lock.write do
        @accepting = false
        @pending = result unless @closed
        @closed
      end
      result.close if abandoned && result.is_a?(VSock::TCP::Socket)
      signal.notify
    end
  end
end
