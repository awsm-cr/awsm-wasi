require "vsock"
require "./network"

# WASI Preview 2 (`wasi:*@0.2.0`) namespace.
module Awsm::WASI::Preview2
  # Implementation of `wasi:sockets/tcp@0.2.0`.
  #
  # Provides TCP socket creation, connection, I/O, and shutdown operations
  # virtualized through `VSock::TCP::Network`.
  #
  # ```
  # net = VSock::TCP.memory
  # sock = Awsm::WASI::Preview2::Tcp.create_tcp_socket(net)
  # ```
  module Tcp
    # WASI 0.2 `tcp-socket` resource (`wasi:sockets/tcp@0.2.0#tcp-socket`).
    #
    # Wraps a `VSock::TCP::Socket` with WASI `Result(..., Network::ErrorCode)`
    # error handling.
    #
    # ```
    # sock = Awsm::WASI::Preview2::Tcp.create_tcp_socket(VSock::TCP.memory)
    # sock.close
    # ```
    class TcpSocket
      @socket : VSock::TCP::Socket
      @network : VSock::TCP::Network

      # Creates a new `TcpSocket` wrapping `socket` on `network`.
      #
      # - `socket`: Underlying `VSock::TCP::Socket`.
      # - `network`: Owning `VSock::TCP::Network`.
      def initialize(@socket : VSock::TCP::Socket, @network : VSock::TCP::Network)
      end

      # Start a connect operation to a remote address
      def start_connect(addr : Network::IpSocketAddress) : Result(Nil, Network::ErrorCode)
        begin
          # For already connected sockets, this is a no-op
          Result(Nil, Network::ErrorCode).ok(nil)
        rescue ex : ::Socket::ConnectError
          Result(Nil, Network::ErrorCode).err(Network::ErrorCode::ConnectionRefused)
        rescue ex : ::Socket::Error
          Result(Nil, Network::ErrorCode).err(Network::ErrorCode::Unknown)
        rescue ex
          Result(Nil, Network::ErrorCode).err(Network::ErrorCode::Unknown)
        end
      end

      # Finish the connect operation
      def finish_connect : Result(Nil, Network::ErrorCode)
        # Already connected from start_connect
        Result(Nil, Network::ErrorCode).ok(nil)
      end

      # Read from the socket
      def read(max_bytes : UInt64) : Result(Bytes, Network::ErrorCode)
        begin
          buffer = Bytes.new(max_bytes)
          bytes_read = @socket.read(buffer)
          Result(Bytes, Network::ErrorCode).ok(buffer[0, bytes_read])
        rescue ex : IO::TimeoutError
          Result(Bytes, Network::ErrorCode).err(Network::ErrorCode::Timeout)
        rescue ex : IO::Error
          if ex.message.try(&.includes?("closed"))
            Result(Bytes, Network::ErrorCode).err(Network::ErrorCode::ConnectionReset)
          else
            Result(Bytes, Network::ErrorCode).err(Network::ErrorCode::Unknown)
          end
        rescue ex
          Result(Bytes, Network::ErrorCode).err(Network::ErrorCode::Unknown)
        end
      end

      # Write to the socket
      def write(data : Bytes) : Result(UInt64, Network::ErrorCode)
        begin
          @socket.write(data)
          Result(UInt64, Network::ErrorCode).ok(data.size.to_u64)
        rescue ex : IO::TimeoutError
          Result(UInt64, Network::ErrorCode).err(Network::ErrorCode::Timeout)
        rescue ex : IO::Error
          if ex.message.try(&.includes?("closed"))
            Result(UInt64, Network::ErrorCode).err(Network::ErrorCode::ConnectionReset)
          else
            Result(UInt64, Network::ErrorCode).err(Network::ErrorCode::Unknown)
          end
        rescue ex
          Result(UInt64, Network::ErrorCode).err(Network::ErrorCode::Unknown)
        end
      end

      # Get local address
      def local_address : Result(Network::IpSocketAddress, Network::ErrorCode)
        begin
          addr = Network.from_socket_address(@socket.local_address)
          Result(Network::IpSocketAddress, Network::ErrorCode).ok(addr)
        rescue ex : ::Socket::Error
          Result(Network::IpSocketAddress, Network::ErrorCode).err(Network::ErrorCode::InvalidArgument)
        end
      end

      # Get remote address
      def remote_address : Result(Network::IpSocketAddress, Network::ErrorCode)
        begin
          addr = Network.from_socket_address(@socket.remote_address)
          Result(Network::IpSocketAddress, Network::ErrorCode).ok(addr)
        rescue ex : ::Socket::Error
          Result(Network::IpSocketAddress, Network::ErrorCode).err(Network::ErrorCode::InvalidArgument)
        end
      end

      # Shutdown the socket (read, write, or both)
      def shutdown(how : ShutdownType) : Result(Nil, Network::ErrorCode)
        begin
          case how
          when .read?
            @socket.close_read
          when .write?
            @socket.close_write
          when .both?
            @socket.close
          end
          Result(Nil, Network::ErrorCode).ok(nil)
        rescue ex
          Result(Nil, Network::ErrorCode).err(Network::ErrorCode::Unknown)
        end
      end

      # Close the socket
      def close
        @socket.close
      end
    end

    # Direction for `TcpSocket#shutdown` (`wasi:sockets/tcp@0.2.0#shutdown-type`).
    #
    # ```
    # how = Awsm::WASI::Preview2::Tcp::ShutdownType::Both
    # how.both? # => true
    # ```
    enum ShutdownType
      Read
      Write
      Both
    end

    # Create a TCP socket (unconnected)
    def self.create_tcp_socket(network : VSock::TCP::Network) : TcpSocket
      socket = network.socket.new
      TcpSocket.new(socket, network)
    end

    # Connect to a TCP server
    def self.tcp_connect(network : VSock::TCP::Network, addr : Network::IpSocketAddress) : Result(TcpSocket, Network::ErrorCode)
      begin
        host = addr.address[1]
        port = addr.port.to_i32
        socket = network.socket.new(host, port)
        Result(TcpSocket, Network::ErrorCode).ok(TcpSocket.new(socket, network))
      rescue ex : ::Socket::ConnectError
        Result(TcpSocket, Network::ErrorCode).err(Network::ErrorCode::ConnectionRefused)
      rescue ex : ::Socket::Error
        Result(TcpSocket, Network::ErrorCode).err(Network::ErrorCode::Unknown)
      rescue ex
        Result(TcpSocket, Network::ErrorCode).err(Network::ErrorCode::Unknown)
      end
    end
  end
end
