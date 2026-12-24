require "../streams/task"
require "./resources"

module Awsm::WASI::Preview2
  # The operations of WASI 0.2 that are started and finished by separate calls.
  # :nodoc:
  module TwoStep
    # The started operation that was not finished yet.
    @started : String?

    # Remembers that *operation* was started, once the block succeeded.
    def start(operation : String, & : ->) : Nil
      raise SystemError.new(ErrorCode::Busy, "another operation is in progress") if @started
      yield
      @started = operation
    end

    def finish(operation : String) : Nil
      raise SystemError.new(ErrorCode::NoOperation, "#{operation} was not started") unless @started == operation
      @started = nil
    end
  end

  # :nodoc:
  class UDPSocket
    include TwoStep
    getter socket : Sockets::UDPSocket

    def initialize(@socket : Sockets::UDPSocket)
    end

    def close : Nil
      socket.close
    end
  end

  # :nodoc:
  class TCPSocket < Pollable
    include TwoStep
    getter socket : Sockets::TCPSocket
    @connecting : Task(Bool)?

    def initialize(@socket : Sockets::TCPSocket)
    end

    def start_connect(address : ::Socket::IPAddress) : Nil
      start("connect") do
        raise SystemError.new(ErrorCode::InvalidState) if socket.connected? || socket.listening?
        Sockets::Address.check_remote(address, socket.family)
        target = socket
        @connecting = Task(Bool).new { target.connect(address); true }
      end
    end

    def finish_connect : Nil
      task = @connecting || raise SystemError.new(ErrorCode::NoOperation)
      raise SystemError.new(ErrorCode::Again) unless task.ready?
      @connecting = nil
      finish("connect")
      task.result
    end

    # What the socket as a whole waits for: a connection being made or accepted.
    private def waiting_for : Pollable?
      @connecting || (socket.listening? ? socket.acceptor : nil)
    end

    def ready? : Bool
      waiting_for.try(&.ready?) != false
    end

    def signal : Signal?
      waiting_for.try(&.signal)
    end

    def close : Nil
      socket.close
    end
  end

  # One direction of a UDP socket, usable until the socket is connected anew.
  # :nodoc:
  class DatagramStream
    getter socket : Sockets::UDPSocket
    property permitted : UInt64 = 0_u64

    def initialize(@socket : Sockets::UDPSocket)
    end
  end

  # The addresses of a host name, once they are known.
  # :nodoc:
  class AddressStream
    getter task : Task(Array(::Socket::IPAddress))

    def initialize(@task)
      @position = 0
    end

    def next : ::Socket::IPAddress?
      raise SystemError.new(ErrorCode::Again) unless @task.ready?
      @task.result[@position]?.tap { @position += 1 }
    end
  end

  # `wasi:sockets`.
  # :nodoc:
  module SocketInterfaces
    extend self

    # Datagrams handled by one call.
    MAX_DATAGRAMS = 16_u64

    NAMES = {
      ErrorCode::Access              => "access-denied",
      ErrorCode::NotPermitted        => "access-denied",
      ErrorCode::Unsupported         => "not-supported",
      ErrorCode::Invalid             => "invalid-argument",
      ErrorCode::NoMemory            => "out-of-memory",
      ErrorCode::TimedOut            => "timeout",
      ErrorCode::Busy                => "concurrency-conflict",
      ErrorCode::NoOperation         => "not-in-progress",
      ErrorCode::Again               => "would-block",
      ErrorCode::InvalidState        => "invalid-state",
      ErrorCode::NotConnected        => "invalid-state",
      ErrorCode::TooManyFiles        => "new-socket-limit",
      ErrorCode::AddressNotAvailable => "address-not-bindable",
      ErrorCode::AddressInUse        => "address-in-use",
      ErrorCode::HostUnreachable     => "remote-unreachable",
      ErrorCode::NetworkUnreachable  => "remote-unreachable",
      ErrorCode::ConnectionRefused   => "connection-refused",
      ErrorCode::ConnectionReset     => "connection-reset",
      ErrorCode::Pipe                => "connection-reset",
      ErrorCode::ConnectionAborted   => "connection-aborted",
      ErrorCode::MessageSize         => "datagram-too-large",
      ErrorCode::NoEntry             => "name-unresolvable",
    }

    def define(linker : Component::Linker) : Nil
      interface(linker, "network") do |definition|
        definition.resource("network", Resources::NETWORK)
        definition.resource("error", Resources::ERROR)
        definition.func("network-error-code") do |call|
          V.option(Resources::ERROR.get(call[0]).as?(SystemError).try { |ex| error(ex) })
        end
      end
      interface(linker, "instance-network") do |definition|
        definition.resource("network", Resources::NETWORK)
        definition.func("instance-network") { |call| Resources::NETWORK.own(call.host, Network.new) }
      end
      interface(linker, "ip-name-lookup") { |definition| lookup(definition) }
      interface(linker, "tcp-create-socket") do |definition|
        definition.resource("network", Resources::NETWORK)
        definition.resource("tcp-socket", Resources::TCP_SOCKET)
        definition.fallible("create-tcp-socket") do |call|
          socket = Sockets::TCPSocket.new(call.host.config.tcp, Bindings::SocketInterfaces.family(call[0]))
          Resources::TCP_SOCKET.own(call.host, TCPSocket.new(socket))
        end
      end
      interface(linker, "tcp") { |definition| tcp(definition) }
      interface(linker, "udp-create-socket") do |definition|
        definition.resource("network", Resources::NETWORK)
        definition.resource("udp-socket", Resources::UDP_SOCKET)
        definition.fallible("create-udp-socket") do |call|
          socket = Sockets::UDPSocket.new(call.host.config.udp, Bindings::SocketInterfaces.family(call[0]))
          Resources::UDP_SOCKET.own(call.host, UDPSocket.new(socket))
        end
      end
      interface(linker, "udp") { |definition| udp(definition) }
    end

    private def interface(linker, name : String, & : Bindings::Definition ->) : Nil
      linker.interface("wasi:sockets/#{name}@#{VERSION}") do |interface|
        yield Bindings::Definition.new(interface, ->(ex : SystemError) { error(ex).as(Value?) })
      end
    end

    private def error(ex : SystemError) : Value
      V.enum(NAMES.fetch(ex.code, "unknown"))
    end

    private def lookup(definition) : Nil
      definition.resource("pollable", Resources::POLLABLE)
      definition.resource("network", Resources::NETWORK)
      definition.resource("resolve-address-stream", Resources::ADDRESS_STREAM)
      definition.fallible("resolve-addresses") do |call|
        host, name = call.host, call.string(1)
        task = Task(Array(::Socket::IPAddress)).new { Bindings::SocketInterfaces.resolve(host, name) }
        Resources::ADDRESS_STREAM.own(host, AddressStream.new(task))
      end
      definition.fallible("[method]resolve-address-stream.resolve-next-address") do |call|
        V.option(Resources::ADDRESS_STREAM.get(call[0]).next.try { |address| Bindings::SocketInterfaces.ip(address) })
      end
      definition.func("[method]resolve-address-stream.subscribe") do |call|
        Resources::POLLABLE.own(call.host, Resources::ADDRESS_STREAM.get(call[0]).task.as(Pollable))
      end
    end

    private def tcp(definition) : Nil
      definition.resource("input-stream", Resources::INPUT_STREAM)
      definition.resource("output-stream", Resources::OUTPUT_STREAM)
      definition.resource("pollable", Resources::POLLABLE)
      definition.resource("network", Resources::NETWORK)
      definition.resource("tcp-socket", Resources::TCP_SOCKET)
      opening(definition)
      Bindings::SocketInterfaces.tcp_options(definition, "") { |call| tcp(call).socket }
      definition.fallible("[method]tcp-socket.accept") do |call|
        socket = tcp(call).socket.try_accept || raise SystemError.new(ErrorCode::Again)
        V.tuple(Resources::TCP_SOCKET.own(call.host, TCPSocket.new(socket)), *streams(call.host, socket))
      end
      definition.fallible("[method]tcp-socket.local-address") { |call| Bindings::SocketInterfaces.address(tcp(call).socket.local_address) }
      definition.fallible("[method]tcp-socket.remote-address") { |call| Bindings::SocketInterfaces.address(tcp(call).socket.remote_address) }
      definition.func("[method]tcp-socket.is-listening") { |call| tcp(call).socket.listening? }
      definition.func("[method]tcp-socket.address-family") { |call| Bindings::SocketInterfaces.family(tcp(call).socket.family) }
      definition.func("[method]tcp-socket.subscribe") { |call| Resources::POLLABLE.own(call.host, tcp(call).as(Pollable)) }
      definition.fallible("[method]tcp-socket.shutdown") do |call|
        socket = tcp(call).socket
        direction = call.enum(1)
        input, output = socket.input, socket.output
        socket.close_read unless direction == "send"
        output.close unless direction == "receive"
      end
    end

    private def opening(definition) : Nil
      definition.fallible("[method]tcp-socket.start-bind") do |call|
        socket = tcp(call)
        socket.start("bind") { socket.socket.bind(Bindings::SocketInterfaces.address(call[2])) }
      end
      definition.fallible("[method]tcp-socket.finish-bind") { |call| tcp(call).finish("bind") }
      definition.fallible("[method]tcp-socket.start-listen") do |call|
        socket = tcp(call)
        socket.start("listen") do
          raise SystemError.new(ErrorCode::InvalidState, "not bound") unless socket.socket.bound?
          socket.socket.listen
        end
      end
      definition.fallible("[method]tcp-socket.finish-listen") { |call| tcp(call).finish("listen") }
      definition.fallible("[method]tcp-socket.start-connect") do |call|
        tcp(call).start_connect(Bindings::SocketInterfaces.address(call[2]))
      end
      definition.fallible("[method]tcp-socket.finish-connect") do |call|
        tcp(call).finish_connect
        V.tuple(*streams(call.host, tcp(call).socket))
      end
    end

    private def tcp(call : Bindings::Call) : TCPSocket
      Resources::TCP_SOCKET.get(call[0])
    end

    private def streams(host : Host, socket : Sockets::TCPSocket) : {Component::Resource, Component::Resource}
      input = InputStream.new(socket.input) { socket.close_read }
      {Resources::INPUT_STREAM.own(host, input), Preview2.output_stream(host, socket.output)}
    end

    private def udp(definition) : Nil
      definition.resource("pollable", Resources::POLLABLE)
      definition.resource("network", Resources::NETWORK)
      definition.resource("udp-socket", Resources::UDP_SOCKET)
      definition.fallible("[method]udp-socket.start-bind") do |call|
        udp(call).start("bind") { udp(call).socket.bind(Bindings::SocketInterfaces.address(call[2])) }
      end
      definition.fallible("[method]udp-socket.finish-bind") { |call| udp(call).finish("bind") }
      definition.fallible("[method]udp-socket.stream") do |call|
        socket = udp(call).socket
        raise SystemError.new(ErrorCode::InvalidState, "not bound") unless socket.bound?
        if remote = call.option(1)
          socket.connect(Bindings::SocketInterfaces.address(remote))
        elsif socket.remote_address?
          socket.disconnect
        end
        V.tuple(
          Resources::INCOMING.own(call.host, DatagramStream.new(socket)),
          Resources::OUTGOING.own(call.host, DatagramStream.new(socket)))
      end
      definition.fallible("[method]udp-socket.local-address") { |call| Bindings::SocketInterfaces.address(udp(call).socket.local_address) }
      definition.fallible("[method]udp-socket.remote-address") { |call| Bindings::SocketInterfaces.address(udp(call).socket.remote_address) }
      definition.func("[method]udp-socket.address-family") { |call| Bindings::SocketInterfaces.family(udp(call).socket.family) }
      definition.func("[method]udp-socket.subscribe") { |call| Resources::POLLABLE.own(call.host, ReadyPollable.new.as(Pollable)) }
      Bindings::SocketInterfaces.udp_options(definition, "") { |call| udp(call).socket }
      datagrams(definition)
    end

    private def udp(call : Bindings::Call) : UDPSocket
      Resources::UDP_SOCKET.get(call[0])
    end

    private def datagrams(definition) : Nil
      definition.resource("incoming-datagram-stream", Resources::INCOMING)
      definition.resource("outgoing-datagram-stream", Resources::OUTGOING)
      definition.fallible("[method]incoming-datagram-stream.receive") do |call|
        socket = Resources::INCOMING.get(call[0]).socket
        received = [] of Value
        while received.size < Math.min(call.u64(1), MAX_DATAGRAMS) && (datagram = socket.try_receive)
          received << V.record({
            "data"           => datagram.data,
            "remote-address" => Bindings::SocketInterfaces.address(datagram.sender),
          } of String => Value)
        end
        V.list(received)
      end
      definition.func("[method]incoming-datagram-stream.subscribe") do |call|
        Resources::POLLABLE.own(call.host, Resources::INCOMING.get(call[0]).socket.incoming.as(Pollable))
      end
      definition.fallible("[method]outgoing-datagram-stream.check-send") do |call|
        Resources::OUTGOING.get(call[0]).permitted = MAX_DATAGRAMS
      end
      definition.fallible("[method]outgoing-datagram-stream.send") { |call| send(call) }
      definition.func("[method]outgoing-datagram-stream.subscribe") do |call|
        Resources::POLLABLE.own(call.host, ReadyPollable.new.as(Pollable))
      end
    end

    # Sends datagrams in order. A failure is only reported if none was sent.
    private def send(call : Bindings::Call) : Value?
      stream = Resources::OUTGOING.get(call[0])
      datagrams = call.list(1)
      raise Error::Trap.new("send exceeds what `check-send` permitted") if datagrams.size > stream.permitted
      stream.permitted -= datagrams.size
      sent = 0_u64
      datagrams.each do |item|
        datagram = item.as(Component::Values::Record)
        remote = datagram["remote-address"].as(Component::Values::Option).value
        stream.socket.send(datagram["data"].as(Bytes), remote.try { |address| Bindings::SocketInterfaces.address(address) })
        sent += 1
      rescue ex : SystemError
        raise ex if sent == 0
        break
      end
      sent
    end
  end
end
