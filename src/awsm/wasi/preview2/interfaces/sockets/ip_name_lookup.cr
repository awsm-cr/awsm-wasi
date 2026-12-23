require "vsock"
require "./network"

# WASI Preview 2 (`wasi:*@0.2.0`) namespace.
module Awsm::WASI::Preview2
  # Implementation of `wasi:sockets/ip-name-lookup@0.2.0`.
  #
  # Provides DNS hostname resolution backed by a `VSock::TCP::Network` provider.
  #
  # ```
  # net = VSock::TCP.system
  # res = Awsm::WASI::Preview2::IpNameLookup.resolve_addresses(net, "localhost")
  # ```
  module IpNameLookup
    # Resolve a hostname to IP addresses
    #
    # Performs DNS resolution to convert a hostname into one or more IP addresses.
    # Returns all resolved addresses for the hostname.
    def self.resolve_addresses(
      tcp_network : VSock::TCP::Network,
      name : String,
    ) : Result(Array(Network::IpAddress), Network::ErrorCode)
      begin
        # Use TCP provider for DNS resolution
        addresses = tcp_network.provider.resolve(name)

        if addresses.empty?
          return Result(Array(Network::IpAddress), Network::ErrorCode).err(Network::ErrorCode::NameUnresolvable)
        end

        # Convert Socket::IPAddress to WASI IP addresses
        wasi_addresses = addresses.map do |addr|
          family = addr.family.inet6? ? Network::IpAddressFamily::IPv6 : Network::IpAddressFamily::IPv4
          {family, addr.address}
        end

        Result(Array(Network::IpAddress), Network::ErrorCode).ok(wasi_addresses)
      rescue ex : ::Socket::Error
        Result(Array(Network::IpAddress), Network::ErrorCode).err(Network::ErrorCode::NameUnresolvable)
      rescue ex
        Result(Array(Network::IpAddress), Network::ErrorCode).err(Network::ErrorCode::Unknown)
      end
    end

    # Resolve socket address (hostname + port)
    #
    # Similar to resolve_addresses but includes port information.
    # Returns all resolved socket addresses for the hostname and port.
    def self.resolve_next_address(
      tcp_network : VSock::TCP::Network,
      name : String,
      port : UInt16?,
    ) : Result(Array(Network::IpSocketAddress), Network::ErrorCode)
      begin
        # Use TCP provider for DNS resolution
        addresses = tcp_network.provider.resolve(name)

        if addresses.empty?
          return Result(Array(Network::IpSocketAddress), Network::ErrorCode).err(Network::ErrorCode::NameUnresolvable)
        end

        # Convert Socket::IPAddress to WASI socket addresses
        wasi_addresses = addresses.map do |addr|
          family = addr.family.inet6? ? Network::IpAddressFamily::IPv6 : Network::IpAddressFamily::IPv4
          ip_addr = {family, addr.address}
          actual_port = port || 0_u16
          Network::IpSocketAddress.new(ip_addr, actual_port)
        end

        Result(Array(Network::IpSocketAddress), Network::ErrorCode).ok(wasi_addresses)
      rescue ex : ::Socket::Error
        Result(Array(Network::IpSocketAddress), Network::ErrorCode).err(Network::ErrorCode::NameUnresolvable)
      rescue ex
        Result(Array(Network::IpSocketAddress), Network::ErrorCode).err(Network::ErrorCode::Unknown)
      end
    end
  end
end
