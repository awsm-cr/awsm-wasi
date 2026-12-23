require "socket"

module Awsm::WASI::Preview2
  # wasi:sockets/network interface
  #
  # Provides core network functionality and error types for socket operations.
  module Network
    # Network error codes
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

    # IP address family
    enum IpAddressFamily
      IPv4
      IPv6
    end

    # IP address representation
    alias IpAddress = {IpAddressFamily, String}

    # IP socket address (IP + port)
    struct IpSocketAddress
      property address : IpAddress
      property port : UInt16

      def initialize(@address : IpAddress, @port : UInt16)
      end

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
