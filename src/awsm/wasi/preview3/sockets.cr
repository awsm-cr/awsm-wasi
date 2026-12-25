require "../streams/view"
require "./resources"

module Awsm::WASI::Preview3
  # :nodoc:
  # A TCP socket whose two directions can each be used by one stream.
  class TCPSocket
    getter socket : Sockets::TCPSocket
    @receiving = false
    @sending = false

    def initialize(@socket : Sockets::TCPSocket)
    end

    # What the peer sends. Works once.
    def input : Streams::Input
      input = socket.input
      raise SystemError.new(ErrorCode::InvalidState, "already receiving") if @receiving
      @receiving = true
      socket.retain
      Streams::InputView.new(input) { stop_receiving }
    end

    # What the peer receives. Works once.
    def output : Streams::Output
      output = socket.output
      raise SystemError.new(ErrorCode::InvalidState, "already sending") if @sending
      @sending = true
      socket.retain
      Streams::OutputView.new(output) do
        output.close
        socket.close
      end
    end

    def close : Nil
      socket.close
    end

    private def stop_receiving : Nil
      socket.close_read
    rescue SystemError
      # The connection is gone already.
    ensure
      socket.close
    end
  end

  # :nodoc:
  # `wasi:sockets`.
  module SocketInterfaces
    extend self

    private NAMES = {
      ErrorCode::Access              => "access-denied",
      ErrorCode::NotPermitted        => "access-denied",
      ErrorCode::Unsupported         => "not-supported",
      ErrorCode::Invalid             => "invalid-argument",
      ErrorCode::NoMemory            => "out-of-memory",
      ErrorCode::TooManyFiles        => "out-of-memory",
      ErrorCode::TimedOut            => "timeout",
      ErrorCode::InvalidState        => "invalid-state",
      ErrorCode::NotConnected        => "invalid-state",
      ErrorCode::AddressNotAvailable => "address-not-bindable",
      ErrorCode::AddressInUse        => "address-in-use",
      ErrorCode::HostUnreachable     => "remote-unreachable",
      ErrorCode::NetworkUnreachable  => "remote-unreachable",
      ErrorCode::ConnectionRefused   => "connection-refused",
      ErrorCode::Pipe                => "connection-broken",
      ErrorCode::ConnectionReset     => "connection-reset",
      ErrorCode::ConnectionAborted   => "connection-aborted",
      ErrorCode::MessageSize         => "datagram-too-large",
    }

    private LOOKUP_NAMES = {
      ErrorCode::Access       => "access-denied",
      ErrorCode::NotPermitted => "access-denied",
      ErrorCode::Invalid      => "invalid-argument",
      ErrorCode::NoEntry      => "name-unresolvable",
      ErrorCode::Again        => "temporary-resolver-failure",
      ErrorCode::Io           => "permanent-resolver-failure",
    }

    private TRANSFERS = Transfers.new(Preview3.open_variant(NAMES.values)) { |ex| SocketInterfaces.error(ex) }

    private ACCEPTED = Types::OwnType.new(Resources::TCP_SOCKET.type)

    def error(ex : SystemError) : Value
      Preview3.case_or_other(NAMES[ex.code]?, ex.message)
    end

    def define(linker : Component::Linker) : Nil
      linker.interface("wasi:sockets/types@#{VERSION}") do |interface|
        definition = Bindings::Definition.new(interface, ->(ex : SystemError) { error(ex).as(Value?) })
        definition.resource("tcp-socket", Resources::TCP_SOCKET)
        tcp(definition)
        definition.resource("udp-socket", Resources::UDP_SOCKET)
        udp(definition)
      end
      linker.interface("wasi:sockets/ip-name-lookup@#{VERSION}") do |interface|
        definition = Bindings::Definition.new(interface, ->(ex : SystemError) {
          Preview3.case_or_other(LOOKUP_NAMES[ex.code]?, ex.message).as(Value?)
        })
        definition.waiting_fallible("resolve-addresses") do |call|
          V.list(Bindings::SocketInterfaces.resolve(call.host, call.string(0)).map { |address| Bindings::SocketInterfaces.ip(address) })
        end
      end
    end

    private def tcp(definition) : Nil
      definition.fallible("[static]tcp-socket.create") do |call|
        socket = Bindings::SocketInterfaces.tcp_socket(call.host, call[0])
        Resources::TCP_SOCKET.own(call.host, TCPSocket.new(socket))
      end
      definition.fallible("[method]tcp-socket.bind") { |call| tcp(call).socket.bind(Bindings::SocketInterfaces.address(call[1])) }
      definition.waiting_fallible("[method]tcp-socket.connect") do |call|
        tcp(call).socket.connect(Bindings::SocketInterfaces.address(call[1]))
      end
      definition.fallible("[method]tcp-socket.listen") { |call| listen(call) }
      definition.func("[method]tcp-socket.send") do |call|
        socket = tcp(call)
        TRANSFERS.consume(call, call.reader(1)) { socket.output }
      end
      definition.func("[method]tcp-socket.receive") do |call|
        socket = tcp(call)
        TRANSFERS.bytes(call) { socket.input }
      end
      definition.func("[method]tcp-socket.get-is-listening") { |call| tcp(call).socket.listening? }
      Bindings::SocketInterfaces.addresses(definition, "tcp-socket", "get-") { |call| tcp(call).socket.as(Sockets::TCPSocket | Sockets::UDPSocket) }
      Bindings::SocketInterfaces.tcp_options(definition, "get-") { |call| tcp(call).socket }
    end

    private def tcp(call : Bindings::Call) : TCPSocket
      Resources::TCP_SOCKET.get(call[0])
    end

    # Listens until the guest drops the returned stream.
    private def listen(call : Bindings::Call) : Value
      socket, host, store = tcp(call).socket, call.host, call.store
      socket.listen
      socket.retain
      writer, reader = store.stream(ACCEPTED)
      abandoned = Latch.new
      # Done at once, so that the guest can bind the same address again.
      writer.on_reader_gone do
        abandoned.open
        socket.close
      end
      host.transfer(store) do
        Transfers.supply(writer, socket.acceptor, abandoned) { accept(host, store, socket, writer) }
      ensure
        writer.close
        socket.close unless abandoned.ready?
      end
      reader
    end

    # Passes on a connection. Returns whether listening can go on.
    private def accept(host : Host, store : Component::Store, socket : Sockets::TCPSocket, writer : Component::StreamWriter) : Bool
      accepted = socket.try_accept || return true
      handle = Resources::TCP_SOCKET.own(host, TCPSocket.new(accepted))
      writer.write([handle] of Value).tap { |taken| store.drop(handle) if !taken && handle.live? }
    rescue ex : SystemError
      # Failures of single connections must not end the stream.
      ex.code.connection_aborted? || ex.code.connection_reset? || ex.code.too_many_files?
    end

    private def udp(definition) : Nil
      definition.fallible("[static]udp-socket.create") do |call|
        Resources::UDP_SOCKET.own(call.host, Bindings::SocketInterfaces.udp_socket(call.host, call[0]))
      end
      definition.fallible("[method]udp-socket.bind") { |call| udp(call).bind(Bindings::SocketInterfaces.address(call[1])) }
      definition.fallible("[method]udp-socket.connect") { |call| udp(call).connect(Bindings::SocketInterfaces.address(call[1])) }
      definition.fallible("[method]udp-socket.disconnect") { |call| udp(call).disconnect }
      definition.waiting_fallible("[method]udp-socket.send") do |call|
        udp(call).send(call.bytes(1), call.option(2).try { |address| Bindings::SocketInterfaces.address(address) })
      end
      definition.waiting_fallible("[method]udp-socket.receive") do |call|
        datagram = udp(call).receive { call.caller.cancelled? || call.store.locked_down? }
        # Nobody receives this error: the call was cancelled, or the store is ending.
        raise SystemError.new(ErrorCode::Interrupted) unless datagram
        V.tuple(datagram.data, Bindings::SocketInterfaces.address(datagram.sender))
      end
      Bindings::SocketInterfaces.addresses(definition, "udp-socket", "get-") { |call| udp(call).as(Sockets::TCPSocket | Sockets::UDPSocket) }
      Bindings::SocketInterfaces.udp_options(definition, "get-") { |call| udp(call) }
    end

    private def udp(call : Bindings::Call) : Sockets::UDPSocket
      Resources::UDP_SOCKET.get(call[0])
    end
  end
end
