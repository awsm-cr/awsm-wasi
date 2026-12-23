require "vsock"

module Awsm::WASI::Preview3
  # WASI 0.3 Sockets interfaces:
  # - `wasi:sockets/types@0.3.0` (`tcp-socket`, `udp-socket` with native `stream<u8>` & `async func`)
  # - `wasi:sockets/ip-name-lookup@0.3.0`
  #
  # Fully virtualized through `VSock` (`VSock.memory` for hermetic in-memory testing/containment
  # or `VSock.system` for host networking).
  module Sockets
    enum ErrorCode : UInt8
      Unknown                =  0
      AccessDenied           =  1
      NotSupported           =  2
      InvalidArgument        =  3
      OutOfMemory            =  4
      Timeout                =  5
      InvalidState           =  6
      AddressNotBindable     =  7
      AddressInUse           =  8
      RemoteUnreachable      =  9
      ConnectionRefused      = 10
      ConnectionReset        = 11
      ConnectionAborted      = 12
      DatagramTooMessageSize = 13
    end

    # WASI 0.3 `tcp-socket` resource backed by `VSock::TCP`
    class TcpSocket
      @network : VSock::TCP::Network
      @socket : VSock::TCP::Socket? = nil
      @server : VSock::TCP::Server? = nil

      def initialize(@network : VSock::TCP::Network, @socket : VSock::TCP::Socket? = nil)
      end

      # `async func connect(host: string, port: u16) -> result<_, error-code>`
      def connect(host : String, port : Int32) : Awsm::WASI::Result(Nil, ErrorCode)
        @socket = @network.socket.new(host, port)
        Awsm::WASI::Result(Nil, ErrorCode).ok(nil)
      rescue ::Socket::ConnectError
        Awsm::WASI::Result(Nil, ErrorCode).err(ErrorCode::ConnectionRefused)
      rescue
        Awsm::WASI::Result(Nil, ErrorCode).err(ErrorCode::Unknown)
      end

      # `listen(host: string, port: u16) -> result<stream<tcp-socket>, error-code>`
      def listen(host : String, port : Int32) : Awsm::WASI::Result(Component::AsyncRuntime::AsyncStream(TcpSocket), ErrorCode)
        server = @network.server.new(host, port)
        @server = server
        stream = Component::AsyncRuntime::AsyncStream(TcpSocket).new(32)

        spawn do
          begin
            loop do
              client = server.accept
              break unless stream.write(TcpSocket.new(@network, client))
            end
          rescue
          ensure
            stream.close_writable
          end
        end

        Awsm::WASI::Result(Component::AsyncRuntime::AsyncStream(TcpSocket), ErrorCode).ok(stream)
      rescue
        Awsm::WASI::Result(Component::AsyncRuntime::AsyncStream(TcpSocket), ErrorCode).err(ErrorCode::AddressInUse)
      end

      # `async func send(data: stream<u8>) -> result<_, error-code>`
      def send(stream : Component::AsyncRuntime::AsyncStream(UInt8)) : Awsm::WASI::Result(Nil, ErrorCode)
        sock = @socket
        return Awsm::WASI::Result(Nil, ErrorCode).err(ErrorCode::InvalidState) unless sock

        loop do
          chunk = stream.read_batch(4096)
          break if chunk.empty?
          bytes = Bytes.new(chunk.size) { |i| chunk[i] }
          sock.write(bytes)
        end
        Awsm::WASI::Result(Nil, ErrorCode).ok(nil)
      rescue
        Awsm::WASI::Result(Nil, ErrorCode).err(ErrorCode::ConnectionReset)
      end

      # `receive() -> tuple<stream<u8>, future<result<_, error-code>>>`
      def receive : {Component::AsyncRuntime::AsyncStream(UInt8), Component::AsyncRuntime::AsyncFuture(Awsm::WASI::Result(Nil, ErrorCode))}
        stream = Component::AsyncRuntime::AsyncStream(UInt8).new(4096)
        done = Component::AsyncRuntime::AsyncFuture(Awsm::WASI::Result(Nil, ErrorCode)).new

        sock = @socket
        unless sock
          stream.close_writable
          done.resolve(Awsm::WASI::Result(Nil, ErrorCode).err(ErrorCode::InvalidState))
          return {stream, done}
        end

        spawn do
          begin
            buf = Bytes.new(4096)
            loop do
              n = sock.read(buf)
              break if n == 0
              n.times { |i| break unless stream.write(buf[i]) }
            end
            stream.close_writable
            done.resolve(Awsm::WASI::Result(Nil, ErrorCode).ok(nil))
          rescue
            stream.close_writable
            done.resolve(Awsm::WASI::Result(Nil, ErrorCode).err(ErrorCode::ConnectionReset))
          end
        end

        {stream, done}
      end

      def close : Nil
        @socket.try(&.close)
        @server.try(&.close)
      end
    end
  end
end
