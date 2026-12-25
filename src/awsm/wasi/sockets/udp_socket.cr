require "../streams/prefetch"
require "./address"
require "./udp_backend"

module Awsm::WASI::Sockets
  # A UDP socket as component guests see it, on a `VSock` network.
  class UDPSocket
    record Datagram, data : Bytes, sender : ::Socket::IPAddress

    # Largest payload that fits in a datagram.
    MAX_DATAGRAM = 65_507

    getter family : ::Socket::Family
    getter hop_limit : UInt8 = 64_u8
    getter receive_buffer : UInt64 = 65_536_u64
    getter send_buffer : UInt64 = 65_536_u64
    @socket : UDPBackend?
    @incoming : Prefetch(Datagram)?
    @remote : ::Socket::IPAddress?
    @closed = false

    # A socket on *network*. Without *allow_listen* it cannot choose its own address.
    def initialize(@network : VSock::UDP::Network, @family : ::Socket::Family, @allow_listen : Bool = true)
    end

    def bound? : Bool
      !@socket.nil?
    end

    def bind(address : ::Socket::IPAddress) : Nil
      Address.check_local(address, family)
      raise SystemError.new(ErrorCode::InvalidState, "already bound") if bound?
      unless @allow_listen || address == Address.unspecified(family)
        raise SystemError.new(ErrorCode::Access, "choosing an address is not allowed")
      end
      open(address)
    end

    # Restricts the socket to one peer.
    def connect(address : ::Socket::IPAddress) : Nil
      Address.check_remote(address, family)
      open(Address.unspecified(family)) unless bound?
      SystemError.translate { socket.connect(address) }
      @remote = address
    end

    def disconnect : Nil
      remote_address
      SystemError.translate { socket.disconnect }
      @remote = nil
    end

    def local_address : ::Socket::IPAddress
      SystemError.translate { socket.local_address }
    end

    def remote_address : ::Socket::IPAddress
      @remote || raise SystemError.new(ErrorCode::InvalidState, "not connected")
    end

    def remote_address? : ::Socket::IPAddress?
      @remote
    end

    # Sends a datagram to *address*, or to the connected peer when it is nil.
    def send(data : Bytes, address : ::Socket::IPAddress? = nil) : Nil
      remote = @remote
      target = address || remote || raise SystemError.new(ErrorCode::Invalid, "no destination")
      raise SystemError.new(ErrorCode::Invalid, "connected to another address") if remote && target != remote
      Address.check_remote(target, family)
      raise SystemError.new(ErrorCode::MessageSize) if data.size > MAX_DATAGRAM
      open(Address.unspecified(family)) unless bound?
      SystemError.translate { socket.send(data, target) }
    end

    # Ready when `#try_receive` may have a datagram.
    def incoming : Pollable
      @incoming || raise SystemError.new(ErrorCode::InvalidState, "not bound")
    end

    # How often `#receive` checks whether anyone still waits for it.
    private CHECK_INTERVAL = 1.second

    # Waits for a datagram from the connected peer, or from anyone.
    def receive : Datagram
      loop do
        try_receive.try { |datagram| return datagram }
        incoming.block
      end
    end

    # Like the other overload, but returns nil once the block returns true. Later
    # datagrams are then left to others.
    def receive(& : -> Bool) : Datagram?
      until yield
        try_receive.try { |datagram| return datagram }
        Pollable.wait([incoming, DeadlinePollable.new(Time.instant + CHECK_INTERVAL)] of Pollable)
      end
    end

    # A datagram that already arrived, or nil.
    def try_receive : Datagram?
      queue = @incoming || raise SystemError.new(ErrorCode::InvalidState, "not bound")
      while datagram = queue.try_take
        remote = @remote
        return datagram if remote.nil? || datagram.sender == remote
      end
    end

    def hop_limit=(value : UInt8)
      @hop_limit = positive(value)
      SystemError.translate { @socket.try(&.hop_limit=(hop_limit.to_i)) }
    end

    def receive_buffer=(value : UInt64)
      @receive_buffer = Math.min(positive(value), 16_u64 << 20)
      apply_buffers
    end

    def send_buffer=(value : UInt64)
      @send_buffer = Math.min(positive(value), 16_u64 << 20)
      apply_buffers
    end

    def close : Nil
      @closed = true
      release
    end

    private def socket : UDPBackend
      @socket || raise SystemError.new(ErrorCode::InvalidState, "not bound")
    end

    private def open(address : ::Socket::IPAddress) : Nil
      raise SystemError.new(ErrorCode::BadDescriptor) if @closed
      socket = @socket = SystemError.translate { UDPBackend.open(@network, address) }
      self.hop_limit = hop_limit
      buffer = Bytes.new(65_536)
      @incoming = Prefetch(Datagram).new(-> {
        size, sender = socket.receive(buffer)
        Datagram.new(buffer[0, size].dup, sender)
      }, ->(_late : Datagram) { })
      apply_buffers
    end

    private def release : Nil
      @incoming.try(&.close)
      @socket.try(&.close)
      @socket = @incoming = nil
    end

    private def apply_buffers : Nil
      @socket.try do |socket|
        socket.set_buffers(receive_buffer.to_i, send_buffer.to_i)
      end
    rescue ::Socket::Error
      # They are hints; a system that refuses one is still usable.
    end

    private def positive(value : T) : T forall T
      raise SystemError.new(ErrorCode::Invalid, "must not be zero") if value == 0
      value
    end
  end
end
