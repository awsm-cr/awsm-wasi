require "../bindings/environment"
require "../bindings/filesystem"
require "../bindings/sockets"
require "./transfers"

module Awsm::WASI::Preview3
  # :nodoc:
  alias V = Component::V
  # :nodoc:
  alias Value = Component::Value
  # :nodoc:
  alias Types = Component::Types

  # :nodoc:
  # The resource types of WASI 0.3, shared by all interfaces that use them.
  module Resources
    TERMINAL_INPUT  = ResourceKind(Bindings::CLIInterfaces::Terminal).new("terminal-input")
    TERMINAL_OUTPUT = ResourceKind(Bindings::CLIInterfaces::Terminal).new("terminal-output")
    DESCRIPTOR      = ResourceKind(FS::Descriptor).new("descriptor")
    TCP_SOCKET      = ResourceKind(TCPSocket).new("tcp-socket")
    UDP_SOCKET      = ResourceKind(Sockets::UDPSocket).new("udp-socket")
  end

  # :nodoc:
  # A variant type whose cases have no payload, except for `other(option<string>)`.
  def self.open_variant(names : Enumerable(String)) : Types::VariantType
    cases = names.uniq.map { |name| Types::Case.new(name, nil) }
    Types::VariantType.new(cases.to_a << Types::Case.new("other", Types::OptionType.new(Types::STRING)))
  end

  # :nodoc:
  # The case called *name*, or `other` if there is none.
  def self.case_or_other(name : String?, message : String?) : Value
    name ? V.variant(name) : V.variant("other", V.option(message))
  end
end
