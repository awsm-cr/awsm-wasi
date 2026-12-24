require "socket"
require "../system_error"

module Awsm::WASI::Sockets
  # The checks WASI prescribes for addresses. All raise `ErrorCode::Invalid`.
  # :nodoc:
  module Address
    extend self

    def check_local(address : ::Socket::IPAddress, family : ::Socket::Family) : Nil
      check(address, family)
    end

    def check_remote(address : ::Socket::IPAddress, family : ::Socket::Family) : Nil
      check(address, family)
      invalid("no port") if address.port == 0
      invalid("unspecified address") if address.unspecified?
    end

    # The address that stands for "any", with a port chosen by the system.
    def unspecified(family : ::Socket::Family) : ::Socket::IPAddress
      ::Socket::IPAddress.new(family.inet6? ? "::" : "0.0.0.0", 0)
    end

    private def check(address : ::Socket::IPAddress, family : ::Socket::Family) : Nil
      invalid("wrong address family") unless address.family == family
      # Dual-stack sockets do not exist in WASI.
      invalid("IPv4-mapped address") if mapped?(address)
      invalid("not a unicast address") if multicast?(address) || address.address == "255.255.255.255"
    end

    private def mapped?(address : ::Socket::IPAddress) : Bool
      address.family.inet6? && address.address.starts_with?("::ffff:") && address.address.includes?('.')
    end

    private def multicast?(address : ::Socket::IPAddress) : Bool
      text = address.address
      return text.starts_with?("ff") && text.index(':') == 4 if address.family.inet6?
      224 <= text.partition('.')[0].to_i < 240
    end

    private def invalid(reason : String) : NoReturn
      raise SystemError.new(ErrorCode::Invalid, reason)
    end
  end
end
