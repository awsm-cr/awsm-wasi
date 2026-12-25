require "socket"
require "vsock"

module Awsm::WASI::Sockets
  # :nodoc:
  # Options that Crystal's sockets keep to themselves.
  module SystemOptions
    {% if flag?(:darwin) || flag?(:bsd) %}
      private IP_TTL            = 4
      private IPV6_UNICAST_HOPS = 4
    {% else %}
      private IP_TTL            =  2
      private IPV6_UNICAST_HOPS = 16
    {% end %}

    def hop_limit=(value : Int32) : Nil
      if family.inet6?
        setsockopt(IPV6_UNICAST_HOPS, value, level: LibC::IPPROTO_IPV6)
      else
        setsockopt(IP_TTL, value, level: LibC::IPPROTO_IP)
      end
    end

    # Keeps an IPv6 socket from also using IPv4, which WASI does not allow.
    def forbid_dual_stack : Nil
      setsockopt(LibC::IPV6_V6ONLY, 1, level: LibC::IPPROTO_IPV6) if family.inet6?
    end
  end

  # :nodoc:
  # A TCP socket of the operating system. Unlike what vsock offers, it can be
  # bound first and then either listen or connect.
  class SystemTCPSocket < ::TCPServer
    include SystemOptions

    # Lets VSock's wrappers own a socket that was opened here.
    class Connection < VSock::TCP::Socket
      def initialize(socket : SystemTCPSocket)
        super(VSock::TCP::Providers::System.new, socket)
      end
    end

    # :ditto:
    class Listener < VSock::TCP::Server
      def initialize(socket : SystemTCPSocket)
        super(VSock::TCP::Providers::System.new, socket)
      end
    end
  end
end
