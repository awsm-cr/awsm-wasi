require "../bindings/environment"
require "../bindings/filesystem"
require "../bindings/sockets"
require "./streams"

module Awsm::WASI::Preview2
  # :nodoc:
  alias V = Component::V
  # :nodoc:
  alias Value = Component::Value

  # The resource types of WASI 0.2, shared by all interfaces that use them.
  # :nodoc:
  module Resources
    POLLABLE         = ResourceKind(Pollable).new("pollable")
    ERROR            = ResourceKind(Exception).new("error")
    INPUT_STREAM     = ResourceKind(InputStream).new("input-stream")
    OUTPUT_STREAM    = ResourceKind(OutputStream).new("output-stream")
    TERMINAL_INPUT   = ResourceKind(Bindings::CLIInterfaces::Terminal).new("terminal-input")
    TERMINAL_OUTPUT  = ResourceKind(Bindings::CLIInterfaces::Terminal).new("terminal-output")
    DESCRIPTOR       = ResourceKind(FS::Descriptor).new("descriptor")
    DIRECTORY_STREAM = ResourceKind(Iterator(FS::Entry)).new("directory-entry-stream")
    NETWORK          = ResourceKind(Network).new("network")
    TCP_SOCKET       = ResourceKind(TCPSocket).new("tcp-socket")
    UDP_SOCKET       = ResourceKind(UDPSocket).new("udp-socket")
    INCOMING         = ResourceKind(DatagramStream).new("incoming-datagram-stream")
    OUTGOING         = ResourceKind(DatagramStream).new("outgoing-datagram-stream")
    ADDRESS_STREAM   = ResourceKind(AddressStream).new("resolve-address-stream")
  end

  # The one network a guest can name; what it reaches is up to the `Config`.
  # :nodoc:
  class Network
  end

  # Hands an input to the guest.
  # :nodoc:
  def self.input_stream(host : Host, source : Streams::Input) : Component::Resource
    Resources::INPUT_STREAM.own(host, InputStream.new(source))
  end

  # Hands an output to the guest.
  # :nodoc:
  def self.output_stream(host : Host, sink : Streams::Output) : Component::Resource
    Resources::OUTPUT_STREAM.own(host, OutputStream.new(sink))
  end
end
