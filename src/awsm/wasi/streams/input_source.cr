require "./input"

module Awsm::WASI
  # Adds readiness and non-blocking reads to any `::IO`.
  #
  # A fiber fetches one chunk at a time, and only once someone asked for data,
  # so at most `Streams::CHUNK` bytes are read ahead of the guest.
  class InputSource < Streams::Input
    private CHUNK = Streams::CHUNK

    getter signal : Signal = Signal.new

    # Wraps *io*; nil is an always-empty stream.
    def initialize(@io : ::IO?)
      @lock = Sync::RWLock.new
      @buffer = Bytes.empty
      @finished = @io.nil?
      @fetching = false
      @failure = nil.as(SystemError?)
    end

    # Whether the underlying stream is an interactive terminal.
    def terminal? : Bool
      WASI.terminal?(@io)
    end

    # True when `#read` would return without blocking. Starts fetching otherwise.
    def ready? : Bool
      @lock.write { settled? || (fetch; false) }
    end

    # Bytes that can be read without blocking.
    def available : Int32
      @lock.read { @buffer.size }
    end

    # True once the stream has ended and everything was consumed.
    def finished? : Bool
      @lock.read { @buffer.empty? && @finished && @failure.nil? }
    end

    # Copies up to `slice.size` bytes, blocking until at least one is there.
    # Returns 0 at the end of the stream. With *peek* the bytes stay buffered.
    def read(slice : Bytes, peek : Bool = false) : Int32
      return 0 if slice.empty?
      loop do
        signal.wait_until { ready? }
        # Another thread may have been faster. That is not the end of the stream.
        count = try_read(slice, peek)
        return count if count
      end
    end

    # Like `#read`, but returns nil instead of blocking.
    def try_read(slice : Bytes, peek : Bool = false) : Int32?
      @lock.write do
        unless settled?
          fetch
          next nil
        end
        if (failure = @failure) && @buffer.empty?
          raise failure
        end
        count = Math.min(slice.size, @buffer.size)
        slice.copy_from(@buffer[0, count])
        @buffer += count unless peek
        count
      end
    end

    # Ends the stream for readers, dropping buffered data.
    def close : Nil
      @lock.write do
        @finished = true
        @buffer = Bytes.empty
      end
      signal.notify
    end

    private def settled? : Bool
      !@buffer.empty? || @finished
    end

    private def fetch : Nil
      return if @fetching
      io = @io || return
      @fetching = true
      spawn(name: "awsm-wasi-input") { fetch_chunk(io) }
    end

    private def fetch_chunk(io : ::IO) : Nil
      chunk = Bytes.new(CHUNK)
      count = 0
      failure = nil
      begin
        count = io.read(chunk)
      rescue ex
        # Streams of the host can fail in their own ways, as over TLS.
        failure = SystemError.wrap(ex)
      end
      @lock.write do
        @fetching = false
        unless @finished
          @buffer = chunk[0, count]
          @failure = failure
          @finished = count == 0
        end
      end
      signal.notify
    end
  end

  # :nodoc:
  def self.terminal?(io : ::IO?) : Bool
    io.is_a?(::IO::FileDescriptor) && !io.closed? && io.tty?
  end
end
