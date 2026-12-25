require "../streams/input_source"
require "../streams/output"
require "../shared"
require "../allowance"
require "./address"
require "./tcp_acceptor"
require "./tcp_backend"

module Awsm::WASI::Sockets
  # A TCP socket as component guests see it, on a `VSock` network.
  class TCPSocket
    include Shared

    # Settings a guest can choose at any time. They are applied as far as the
    # network and the operating system support them.
    class Options
      property keep_alive : Bool = false
      getter keep_alive_idle : Time::Span = 2.hours
      getter keep_alive_interval : Time::Span = 75.seconds
      getter keep_alive_count : UInt32 = 9_u32
      getter hop_limit : UInt8 = 64_u8
      getter receive_buffer : UInt64 = 65_536_u64
      getter send_buffer : UInt64 = 65_536_u64
      getter backlog : UInt64 = 128_u64

      private MAX_SECONDS = 32_767_u64

      # Longest and shortest values are clamped to what systems accept, and
      # fractions of seconds are rounded up.
      def keep_alive_idle=(nanoseconds : UInt64)
        @keep_alive_idle = seconds(nanoseconds)
      end

      def keep_alive_interval=(nanoseconds : UInt64)
        @keep_alive_interval = seconds(nanoseconds)
      end

      def keep_alive_count=(value : UInt32)
        @keep_alive_count = Math.min(positive(value), 127_u32)
      end

      def hop_limit=(value : UInt8)
        @hop_limit = positive(value)
      end

      def receive_buffer=(value : UInt64)
        @receive_buffer = buffer(value)
      end

      def send_buffer=(value : UInt64)
        @send_buffer = buffer(value)
      end

      def backlog=(value : UInt64)
        @backlog = Math.min(positive(value), 4096_u64)
      end

      def apply(socket : VSock::TCP::Socket) : Nil
        socket.keepalive = keep_alive
        socket.tcp_keepalive_idle = keep_alive_idle.total_seconds.to_i
        socket.tcp_keepalive_interval = keep_alive_interval.total_seconds.to_i
        socket.tcp_keepalive_count = keep_alive_count.to_i
        socket.recv_buffer_size = receive_buffer.to_i
        socket.send_buffer_size = send_buffer.to_i
      rescue ::Socket::Error
        # They are hints; a system that refuses one is still usable.
      end

      private def positive(value : T) : T forall T
        raise SystemError.new(ErrorCode::Invalid, "must not be zero") if value == 0
        value
      end

      private def seconds(nanoseconds : UInt64) : Time::Span
        rounded = positive(nanoseconds) // 1_000_000_000 + (nanoseconds % 1_000_000_000 == 0 ? 0 : 1)
        Math.min(rounded, MAX_SECONDS).to_i.seconds
      end

      private def buffer(value : UInt64) : UInt64
        Math.min(positive(value), 16_u64 << 20)
      end
    end

    private enum State
      Unbound
      Bound
      Listening
      Connecting
      Connected
      Closed
    end

    getter family : ::Socket::Family
    getter options : Options
    # Only accepted connections have none.
    @network : VSock::TCP::Network?
    @backend : TCPBackend?
    @state = State::Unbound
    @acceptor : TCPAcceptor?
    @connection : VSock::TCP::Socket?
    @input : InputSource?
    @output : Streams::BufferedOutput?

    # Counts closed sockets that still send. There are no bounds without it.
    @leftovers : Allowance?

    # A socket on *network*, which can only connect unless *allow_listen* is set.
    def initialize(@network : VSock::TCP::Network, @family : ::Socket::Family, @allow_listen : Bool = true, *, @leftovers : Allowance? = nil)
      @options = Options.new
    end

    # An accepted connection.
    protected def initialize(connection : VSock::TCP::Socket, @family, @options : Options, @leftovers : Allowance?)
      @allow_listen = false
      connected(connection)
    end

    def bind(address : ::Socket::IPAddress) : Nil
      Address.check_local(address, family)
      require_state(State::Unbound)
      raise SystemError.new(ErrorCode::Access, "listening is not allowed") unless @allow_listen
      SystemError.translate { backend.bind(address) }
      @state = State::Bound
    end

    # Starts listening, on a port chosen by the system unless bound before.
    def listen : Nil
      bind(Address.unspecified(family)) if @state.unbound?
      require_state(State::Bound)
      @acceptor = TCPAcceptor.new(SystemError.translate { backend.listen(options.backlog.to_i) })
      @state = State::Listening
    end

    # Waits until connected.
    def connect(address : ::Socket::IPAddress) : Nil
      require_state(State::Unbound, State::Bound)
      Address.check_remote(address, family)
      @state = State::Connecting
      connection = SystemError.translate { backend.connect(address) }
      if @state.closed?
        connection.close
        raise SystemError.new(ErrorCode::ConnectionAborted)
      end
      connected(connection)
    rescue ex : SystemError
      # A socket that failed to connect cannot be used again.
      dispose if @state.connecting?
      raise ex
    end

    # Ready when `#try_accept` has something to report.
    def acceptor : TCPAcceptor
      @acceptor || raise SystemError.new(ErrorCode::InvalidState, "not listening")
    end

    # A waiting connection, or nil.
    def try_accept : TCPSocket?
      acceptor.try_take.try { |socket| adopt(socket) }
    end

    # Waits for a connection.
    def accept : TCPSocket
      adopt(acceptor.take)
    end

    def bound? : Bool
      @state.bound?
    end

    def listening? : Bool
      @state.listening?
    end

    def connected? : Bool
      @state.connected?
    end

    def local_address : ::Socket::IPAddress
      SystemError.translate do
        case @state
        when .bound?     then backend.local_address
        when .listening? then acceptor.server.local_address
        when .connected? then connection.local_address
        else                  raise SystemError.new(ErrorCode::InvalidState, "not bound")
        end
      end
    end

    def remote_address : ::Socket::IPAddress
      SystemError.translate { connection.remote_address }
    end

    # What the peer sends.
    def input : InputSource
      @input || raise SystemError.new(ErrorCode::InvalidState, "not connected")
    end

    # What the peer receives. Closing it tells the peer that nothing follows.
    def output : Streams::BufferedOutput
      @output || raise SystemError.new(ErrorCode::InvalidState, "not connected")
    end

    # Stops receiving: whatever still arrives is refused or dropped.
    def close_read : Nil
      input.close
      SystemError.translate { connection.close_read }
    end

    def hop_limit=(value : UInt8)
      options.hop_limit = value
      SystemError.translate { @backend.try(&.hop_limit=(options.hop_limit.to_i)) }
    end

    # Changes options and applies them if connected.
    def configure(& : Options ->) : Nil
      yield options
      @connection.try { |connection| options.apply(connection) }
    end

    # Longest wait for unsent data when closing.
    private LINGER = 5.seconds

    # :nodoc:
    # Closes the socket once written data was sent, for at most a few seconds. A
    # guest that leaves too many such sockets behind loses what they did not send.
    def dispose : Nil
      return if @state.closed?
      @state = State::Closed
      @acceptor.try(&.close)
      @input.try(&.close)
      connection, output = @connection, @output
      linger(connection, output) if connection && output
      @backend.try(&.close) unless connection
    end

    private def linger(connection : VSock::TCP::Socket, output : Streams::BufferedOutput) : Nil
      leftovers = @leftovers
      return connection.close unless leftovers.nil? || leftovers.take?
      output.close
      spawn(name: "awsm-wasi-linger") do
        output.drain(LINGER)
        connection.close
      ensure
        leftovers.try(&.give)
      end
    end

    private def connected(connection : VSock::TCP::Socket) : Nil
      options.apply(connection)
      @connection = connection
      @input = InputSource.new(connection)
      @output = Streams::BufferedOutput.new(connection) { connection.close_write }
      @state = State::Connected
    end

    private def adopt(socket : VSock::TCP::Socket) : TCPSocket
      TCPSocket.new(socket, family, options.dup, @leftovers)
    end

    private def connection : VSock::TCP::Socket
      @connection || raise SystemError.new(ErrorCode::InvalidState, "not connected")
    end

    private def backend : TCPBackend
      @backend ||= begin
        network = @network || raise SystemError.new(ErrorCode::InvalidState, "already connected")
        TCPBackend.for(network, family).tap(&.hop_limit=(options.hop_limit.to_i))
      end
    end

    private def require_state(*states : State) : Nil
      raise SystemError.new(ErrorCode::InvalidState, "socket is #{@state.to_s.downcase}") unless states.includes?(@state)
    end
  end
end
