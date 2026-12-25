require "./input"

module Awsm::WASI::Streams
  # A sink for bytes that never blocks. Ready when `#room` would no longer be 0,
  # including because the stream failed.
  abstract class Output < Pollable
    # How many bytes `#write` accepts now. Raises when the stream failed.
    abstract def room : UInt64

    # Accepts all of *bytes*, which must fit in `#room`.
    abstract def write(bytes : Bytes) : Nil

    # Starts delivering what was written. There is no room until that is done.
    abstract def flush : Nil

    # Ends the stream, still delivering what was written.
    abstract def close : Nil

    # Writes everything, waiting as needed. See `Pollable#block` for *interrupt*.
    def write_all(bytes : Bytes, interrupt : Pollable? = nil) : Nil
      until bytes.empty?
        count = Math.min(wait_for_room(interrupt), bytes.size).to_i
        write(bytes[0, count])
        bytes += count
      end
    end

    # Waits until everything written was delivered.
    def deliver(interrupt : Pollable? = nil) : Nil
      flush
      wait_for_room(interrupt)
    end

    private def wait_for_room(interrupt : Pollable?) : UInt64
      loop do
        room = self.room
        return room if room > 0
        block(interrupt)
      end
    end
  end

  # Writes to one of the host's streams at once; nil discards. The stream stays
  # open, since the host may still be using it.
  class IOOutput < Output
    def initialize(@io : ::IO?)
    end

    # Whether the underlying stream is an interactive terminal.
    def terminal? : Bool
      WASI.terminal?(@io)
    end

    def ready? : Bool
      true
    end

    def room : UInt64
      CHUNK.to_u64
    end

    # Does not leave bytes in a buffer of the host, since guests rely on output
    # being visible at once.
    def write(bytes : Bytes) : Nil
      SystemError.translate { @io.try(&.write(bytes)) }
      flush
    end

    def flush : Nil
      SystemError.translate { @io.try(&.flush) }
    end

    def close : Nil
      flush
    end
  end

  # Writes to a file from an offset on, or at its end when that is nil.
  class FileOutput < Output
    def initialize(@descriptor : FS::Descriptor, @offset : UInt64?)
      @descriptor.checked_output.retain
    end

    def ready? : Bool
      true
    end

    def room : UInt64
      CHUNK.to_u64
    end

    def write(bytes : Bytes) : Nil
      @descriptor.write(bytes, @offset)
      @offset.try { |offset| @offset = offset + bytes.size }
    end

    def flush : Nil
    end

    def close : Nil
      @descriptor.close
    end
  end

  # Writes to an IO that may block, from a fiber of its own.
  class BufferedOutput < Output
    getter signal : Signal = Signal.new

    # The block runs once everything was delivered after `#close`.
    def initialize(@io : ::IO, &@finish : ->)
      @lock = Sync::RWLock.new
      @pending = Bytes.empty
      @writing = false
      @flushing = false
      @closed = @finished = false
      @failure = nil.as(SystemError?)
    end

    def ready? : Bool
      @lock.read { settled? || available > 0 }
    end

    def room : UInt64
      @lock.read do
        check_open
        available
      end
    end

    def write(bytes : Bytes) : Nil
      @lock.write do
        check_open
        joined = Bytes.new(@pending.size + bytes.size)
        @pending.copy_to(joined)
        bytes.copy_to(joined + @pending.size)
        @pending = joined
        start
      end
    end

    def flush : Nil
      @lock.write { @flushing = @writing }
    end

    def close : Nil
      @lock.write do
        next if @closed
        @closed = true
        start
      end
      signal.notify
    end

    # Waits until everything written before `#close` was delivered or *limit*
    # has passed.
    def drain(limit : Time::Span) : Nil
      Pollable.wait([Drained.new(self), DeadlinePollable.new(Time.instant + limit)] of Pollable)
    end

    protected def idle? : Bool
      @lock.read { !@writing }
    end

    private def check_open : Nil
      @failure.try { |failure| raise failure }
      raise SystemError.new(ErrorCode::Pipe) if @closed
    end

    private def settled? : Bool
      @closed || !@failure.nil?
    end

    private def available : UInt64
      @flushing ? 0_u64 : (CHUNK - Math.min(@pending.size, CHUNK)).to_u64
    end

    private def start : Nil
      return if @writing
      @writing = true
      spawn(name: "awsm-wasi-output") { run }
    end

    private def run : Nil
      loop do
        case step = next_step
        in Bytes     then send(step)
        in .finish?  then finish
        in .suspend? then break
        end
        signal.notify
      end
      signal.notify
    end

    private enum Step
      Finish
      Suspend
    end

    private def next_step : Bytes | Step
      @lock.write do
        if !@pending.empty? && @failure.nil?
          pending, @pending = @pending, Bytes.empty
          next pending
        end
        if @closed && !@finished
          @finished = true
          next Step::Finish
        end
        @writing = @flushing = false
        Step::Suspend
      end
    end

    private def send(bytes : Bytes) : Nil
      SystemError.translate do
        @io.write(bytes)
        @io.flush
      end
    rescue ex : SystemError
      @lock.write { @failure = ex }
    end

    private def finish : Nil
      SystemError.translate { @finish.call }
    rescue SystemError
      # The peer is gone; nobody is left to tell.
    end

    private class Drained < Pollable
      def initialize(@output : BufferedOutput)
      end

      def ready? : Bool
        @output.idle?
      end

      def signal : Signal?
        @output.signal
      end
    end
  end
end
