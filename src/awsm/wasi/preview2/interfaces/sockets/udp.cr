require "vsock"
require "./network"

# WASI Preview 2 (`wasi:*@0.2.0`) namespace.
module Awsm::WASI::Preview2
  # Implementation of `wasi:sockets/udp@0.2.0`.
  #
  # Provides UDP socket creation, binding, datagram send/receive, and local
  # address queries virtualized through `VSock::UDP::Network`.
  #
  # ```
  # net = VSock::UDP.memory
  # sock = Awsm::WASI::Preview2::Udp.create_udp_socket(net)
  # ```
  module Udp
    # WASI 0.2 `udp-socket` resource (`wasi:sockets/udp@0.2.0#udp-socket`).
    #
    # Wraps a `VSock::UDP::Socket` with WASI `Result(..., Network::ErrorCode)`
    # error handling.
    #
    # ```
    # sock = Awsm::WASI::Preview2::Udp.create_udp_socket(VSock::UDP.memory)
    # sock.close
    # ```
    class UdpSocket
      @socket : VSock::UDP::Socket
      @network : VSock::UDP::Network

      # Creates a new `UdpSocket` wrapping `socket` on `network`.
      #
      # - `socket`: Underlying `VSock::UDP::Socket`.
      # - `network`: Owning `VSock::UDP::Network`.
      def initialize(@socket : VSock::UDP::Socket, @network : VSock::UDP::Network)
      end

      # Send a datagram to a specific address
      def send(data : Bytes, remote_address : Network::IpSocketAddress) : Result(UInt64, Network::ErrorCode)
        begin
          addr = Network.to_socket_address(remote_address)
          bytes_sent = @socket.send(data, to: addr)
          Result(UInt64, Network::ErrorCode).ok(bytes_sent.to_u64)
        rescue ex : IO::TimeoutError
          Result(UInt64, Network::ErrorCode).err(Network::ErrorCode::Timeout)
        rescue ex : IO::Error
          Result(UInt64, Network::ErrorCode).err(Network::ErrorCode::Unknown)
        rescue ex
          Result(UInt64, Network::ErrorCode).err(Network::ErrorCode::Unknown)
        end
      end

      # Receive a datagram
      def receive(max_bytes : UInt64) : Result({Bytes, Network::IpSocketAddress}, Network::ErrorCode)
        begin
          buffer = Bytes.new(max_bytes)
          bytes_read, sender = @socket.receive(buffer)
          wasi_addr = Network.from_socket_address(sender)
          Result({Bytes, Network::IpSocketAddress}, Network::ErrorCode).ok({buffer[0, bytes_read], wasi_addr})
        rescue ex : IO::TimeoutError
          Result({Bytes, Network::IpSocketAddress}, Network::ErrorCode).err(Network::ErrorCode::Timeout)
        rescue ex : IO::Error
          Result({Bytes, Network::IpSocketAddress}, Network::ErrorCode).err(Network::ErrorCode::Unknown)
        rescue ex
          Result({Bytes, Network::IpSocketAddress}, Network::ErrorCode).err(Network::ErrorCode::Unknown)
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

      # Close the socket
      def close
        @socket.close
      end
    end

    # Create a UDP socket
    def self.create_udp_socket(network : VSock::UDP::Network) : UdpSocket
      socket = network.socket.new
      UdpSocket.new(socket, network)
    end

    # Create a UDP socket bound to a specific address
    def self.create_bound_udp_socket(network : VSock::UDP::Network, local_address : Network::IpSocketAddress) : Result(UdpSocket, Network::ErrorCode)
      begin
        host = local_address.address[1]
        port = local_address.port.to_i32
        socket = network.socket.new
        socket.bind(host, port)
        Result(UdpSocket, Network::ErrorCode).ok(UdpSocket.new(socket, network))
      rescue ex : ::Socket::BindError
        Result(UdpSocket, Network::ErrorCode).err(Network::ErrorCode::AddressInUse)
      rescue ex : ::Socket::Error
        Result(UdpSocket, Network::ErrorCode).err(Network::ErrorCode::Unknown)
      rescue ex
        Result(UdpSocket, Network::ErrorCode).err(Network::ErrorCode::Unknown)
      end
    end
  end
end
