require "socket"

# WASI Preview 2 (`wasi:*@0.2.0`) namespace.
module Awsm::WASI::Preview2
  # Implementation of `wasi:sockets/network@0.2.0`.
  #
  # Provides core network address types, error codes, and conversions between
  # Crystal `::Socket::IPAddress` and WASI `IpSocketAddress`.
  #
  # ```
  # addr = Awsm::WASI::Preview2::Network::IpSocketAddress.new(
  #   Awsm::WASI::Preview2::Network::IpAddressFamily::IPv4, "127.0.0.1", 8080_u16
  # )
  # ```
  module Network
    # Network error codes (`wasi:sockets/network@0.2.0#error-code`).
    #
    # ```
    # err = Awsm::WASI::Preview2::Network::ErrorCode::ConnectionRefused
    # err.connection_refused? # => true
    # ```
    enum ErrorCode
      # Unknown error
      Unknown
      # Access denied
      AccessDenied
      # Address not available
      AddressNotAvailable
      # Address already in use
      AddressInUse
      # Remote address not reachable
      AddressNotReachable
      # Connection aborted
      ConnectionAborted
      # Connection refused
      ConnectionRefused
      # Connection reset
      ConnectionReset
      # Host unreachable
      HostUnreachable
      # Network down
      NetworkDown
      # Network unreachable
      NetworkUnreachable
      # Connection timed out
      Timeout
      # Invalid argument
      InvalidArgument
      # Operation would block
      WouldBlock
      # Name could not be resolved
      NameUnresolvable
    end

    # IP address family (`wasi:sockets/network@0.2.0#ip-address-family`).
    #
    # ```
    # fam = Awsm::WASI::Preview2::Network::IpAddressFamily::IPv4
    # fam.ipv4? # => true
    # ```
    enum IpAddressFamily
      IPv4
      IPv6
    end

    # IP address representation as `{IpAddressFamily, String}`.
    alias IpAddress = {IpAddressFamily, String}

    # IP socket address combining an `IpAddress` and a `UInt16` port
    # (`wasi:sockets/network@0.2.0#ip-socket-address`).
    #
    # ```
    # addr = Awsm::WASI::Preview2::Network::IpSocketAddress.new(
    #   Awsm::WASI::Preview2::Network::IpAddressFamily::IPv4, "127.0.0.1", 8080_u16
    # )
    # addr.port # => 8080_u16
    # ```
    struct IpSocketAddress
      property address : IpAddress
      property port : UInt16

      # Creates an `IpSocketAddress` from an `IpAddress` tuple and `port`.
      #
      # - `address`: `{IpAddressFamily, String}` tuple.
      # - `port`: TCP/UDP port number (`0..65535`).
      def initialize(@address : IpAddress, @port : UInt16)
      end

      # Creates an `IpSocketAddress` from an `IpAddressFamily`, `host` string, and `port`.
      #
      # - `family`: `IpAddressFamily::IPv4` or `IpAddressFamily::IPv6`.
      # - `host`: IP address string (e.g., `"127.0.0.1"` or `"::1"`).
      # - `port`: TCP/UDP port number (`0..65535`).
      def initialize(family : IpAddressFamily, host : String, @port : UInt16)
        @address = {family, host}
      end
    end

    # Convert Socket::IPAddress to WASI IP socket address
    def self.from_socket_address(addr : ::Socket::IPAddress) : IpSocketAddress
      family = addr.family.inet6? ? IpAddressFamily::IPv6 : IpAddressFamily::IPv4
      IpSocketAddress.new(family, addr.address, addr.port.to_u16)
    end

    # Convert WASI IP socket address to Socket::IPAddress
    def self.to_socket_address(addr : IpSocketAddress) : ::Socket::IPAddress
      ::Socket::IPAddress.new(addr.address[1], addr.port.to_i32)
    end
  end
end
