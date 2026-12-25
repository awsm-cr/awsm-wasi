require "../bindings/environment"
require "../bindings/filesystem"
require "../bindings/sockets"
require "./streams"

module Awsm::WASI::Preview2
  # :nodoc:
  alias V = Component::V
  # :nodoc:
  alias Value = Component::Value

  # :nodoc:
  # The resource types of WASI 0.2, shared by all interfaces that use them.
  module Resources
    POLLABLE         = ResourceKind(Subscription).new("pollable")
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

  # :nodoc:
  # A `pollable`. It belongs to what it was made from, which it does not close.
  class Subscription
    getter pollable : Pollable

    def initialize(@pollable : Pollable, @parent : Host::Handle? = nil)
      @parent.try(&.adopt)
    end

    def close : Nil
      @parent.try(&.disown)
    end
  end

  # :nodoc:
  # The one network a guest can name; what it reaches is up to the `Config`.
  class Network
  end

  # :nodoc:
  # Hands a pollable to the guest, which must drop it before *parent*.
  def self.subscribe(host : Host, pollable : Pollable, parent : Host::Handle? = nil) : Component::Resource
    Resources::POLLABLE.own(host, Subscription.new(pollable, parent))
  end

  # An `input-stream` that a host can pass to a component's function, which reads
  # *io* through it. *host* belongs to the component's store.
  def self.input_stream(host : Host, io : ::IO) : Component::Resource
    input_stream(host, InputSource.new(io))
  end

  # An `output-stream` that a host can pass to a component's function, which writes
  # to *io* through it. *host* belongs to the component's store.
  #
  # ```
  # stream = Awsm::WASI::Preview2.output_stream(host, STDOUT)
  # instance.call("write-report", stream)
  # ```
  def self.output_stream(host : Host, io : ::IO) : Component::Resource
    output_stream(host, Streams::IOOutput.new(io))
  end

  # :nodoc:
  # Hands an input to the guest.
  def self.input_stream(host : Host, source : Streams::Input) : Component::Resource
    Resources::INPUT_STREAM.own(host, InputStream.new(source))
  end

  # :nodoc:
  # Hands an output to the guest.
  def self.output_stream(host : Host, sink : Streams::Output) : Component::Resource
    Resources::OUTPUT_STREAM.own(host, OutputStream.new(sink))
  end
end
