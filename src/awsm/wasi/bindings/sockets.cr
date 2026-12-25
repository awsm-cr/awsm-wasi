require "uri/punycode"
require "../sockets/tcp_socket"
require "../sockets/udp_socket"
require "./definition"

module Awsm::WASI::Bindings
  # Values and options that `wasi:sockets` shares between versions.
  module SocketInterfaces
    extend self

    def family(value : Value) : ::Socket::Family
      value.as(Component::Values::Enum).name == "ipv6" ? ::Socket::Family::INET6 : ::Socket::Family::INET
    end

    def family(family : ::Socket::Family) : Value
      V.enum(family.inet6? ? "ipv6" : "ipv4")
    end

    # Decodes an `ip-socket-address`.
    def address(value : Value) : ::Socket::IPAddress
      variant = value.as(Component::Values::Variant)
      record = variant.payload.as(Component::Values::Record)
      parts = record["address"].as(Component::Values::Tuple)
      port = record["port"].as(UInt16)
      return ::Socket::IPAddress.v4(StaticArray(UInt8, 4).new { |i| parts[i].as(UInt8) }, port) if variant.name == "ipv4"
      scope = record["scope-id"].as(UInt32)
      raise SystemError.new(ErrorCode::Invalid, "scope out of range") if scope > Int32::MAX
      ::Socket::IPAddress.v6(StaticArray(UInt16, 8).new { |i| parts[i].as(UInt16) }, port, scope.to_i)
    end

    # Encodes an `ip-socket-address`.
    def address(address : ::Socket::IPAddress) : Value
      port = address.port.to_u16
      if address.family.inet6?
        V.variant("ipv6", V.record({
          "port"      => port,
          "flow-info" => 0_u32,
          "address"   => ip_parts(address),
          "scope-id"  => address.zone_id.to_u32,
        } of String => Value))
      else
        V.variant("ipv4", V.record({"port" => port, "address" => ip_parts(address)} of String => Value))
      end
    end

    # Encodes an `ip-address`.
    def ip(address : ::Socket::IPAddress) : Value
      V.variant(address.family.inet6? ? "ipv6" : "ipv4", ip_parts(address))
    end

    private def ip_parts(address : ::Socket::IPAddress) : Value
      text = address.address.partition('%')[0]
      if address.family.inet6?
        fields = ::Socket::IPAddress.parse_v6_fields?(text) || raise SystemError.new(ErrorCode::Io, "unreadable address")
        V.tuple(*{fields[0], fields[1], fields[2], fields[3], fields[4], fields[5], fields[6], fields[7]})
      else
        fields = ::Socket::IPAddress.parse_v4_fields?(text) || raise SystemError.new(ErrorCode::Io, "unreadable address")
        V.tuple(*{fields[0], fields[1], fields[2], fields[3]})
      end
    end

    # A new socket of the family *value* on the granted network.
    def tcp_socket(host : Host, value : Value) : Sockets::TCPSocket
      Sockets::TCPSocket.new(granted(host.config.tcp), family(value), host.config.allow_listen?, leftovers: host.leftovers)
    end

    # :ditto:
    def udp_socket(host : Host, value : Value) : Sockets::UDPSocket
      Sockets::UDPSocket.new(granted(host.config.udp), family(value), host.config.allow_listen?)
    end

    private def granted(network : T?) : T forall T
      network || raise SystemError.new(ErrorCode::Access, "no network was granted")
    end

    # What a host name consists of; those that are not ASCII were encoded.
    private HOST_NAME = /\A[a-z0-9_-]+(\.[a-z0-9_-]+)*\.?\z/i

    # The longest name in UTF-8 that can fit in the 254 characters that a host name
    # may have once encoded. Encoding longer ones would take very long.
    private MAX_NAME_BYTES = 254 * 4

    # Resolves a name with the resolver of the granted network.
    def resolve(host : Host, name : String) : Array(::Socket::IPAddress)
      provider = granted(host.config.tcp).provider
      raise SystemError.new(ErrorCode::Invalid, "not a host name") if name.bytesize > MAX_NAME_BYTES
      literal = name.lchop('[').rchop(']')
      if ::Socket::IPAddress.valid?(literal)
        return [::Socket::IPAddress.new(literal, 0)]
      end
      raise SystemError.new(ErrorCode::Access, "looking up names is not allowed") unless host.config.allow_name_lookup?
      name = URI::Punycode.to_ascii(name)
      raise SystemError.new(ErrorCode::Invalid, "not a host name") unless name.bytesize <= 254 && name.matches?(HOST_NAME)
      addresses = SystemError.translate { provider.resolve(name) }
      raise SystemError.new(ErrorCode::NoEntry, "unknown host") if addresses.empty?
      addresses
    end

    # The options of a TCP socket, which the block finds for a call. *getter*
    # precedes the names of functions that read an option.
    def tcp_options(definition : Definition, getter : String, &socket : Call -> Sockets::TCPSocket) : Nil
      # Named here because the compiler does not see a block used only by macros.
      find = socket
      definition.fallible("[method]tcp-socket.set-listen-backlog-size") do |call|
        find.call(call).options.backlog = call.u64(1)
        nil
      end
      {% for option in [
                         {"keep-alive-enabled", "keep_alive", "bool"},
                         {"keep-alive-count", "keep_alive_count", "u32"},
                         {"receive-buffer-size", "receive_buffer", "u64"},
                         {"send-buffer-size", "send_buffer", "u64"},
                         {"keep-alive-idle-time", "keep_alive_idle", "u64"},
                         {"keep-alive-interval", "keep_alive_interval", "u64"},
                       ] %}
        definition.fallible("[method]tcp-socket.#{getter}{{option[0].id}}") do |call|
          value = find.call(call).options.{{option[1].id}}
          value.is_a?(Time::Span) ? value.total_nanoseconds.to_u64 : value
        end
        definition.fallible("[method]tcp-socket.set-{{option[0].id}}") do |call|
          value = call.{{option[2].id}}(1)
          find.call(call).configure(&.{{option[1].id}}=(value))
        end
      {% end %}
      definition.fallible("[method]tcp-socket.#{getter}hop-limit") { |call| find.call(call).options.hop_limit }
      definition.fallible("[method]tcp-socket.set-hop-limit") do |call|
        find.call(call).hop_limit = call.u8(1)
        nil
      end
    end

    # The parts of `udp-socket` and `tcp-socket` that tell addresses.
    def addresses(definition : Definition, noun : String, getter : String, &socket : Call -> Sockets::TCPSocket | Sockets::UDPSocket) : Nil
      definition.fallible("[method]#{noun}.#{getter}local-address") { |call| address(socket.call(call).local_address) }
      definition.fallible("[method]#{noun}.#{getter}remote-address") { |call| address(socket.call(call).remote_address) }
      definition.func("[method]#{noun}.#{getter}address-family") { |call| family(socket.call(call).family) }
    end

    # The options of a UDP socket.
    def udp_options(definition : Definition, getter : String, &socket : Call -> Sockets::UDPSocket) : Nil
      # Named here because the compiler does not see a block used only by macros.
      find = socket
      {% for option in [
                         {"unicast-hop-limit", "hop_limit", "u8"},
                         {"receive-buffer-size", "receive_buffer", "u64"},
                         {"send-buffer-size", "send_buffer", "u64"},
                       ] %}
        definition.fallible("[method]udp-socket.#{getter}{{option[0].id}}") { |call| find.call(call).{{option[1].id}} }
        definition.fallible("[method]udp-socket.set-{{option[0].id}}") do |call|
          find.call(call).{{option[1].id}} = call.{{option[2].id}}(1)
          nil
        end
      {% end %}
    end
  end
end
