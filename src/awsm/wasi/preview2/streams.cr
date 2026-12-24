require "../streams/output"
require "../bindings/definition"

module Awsm::WASI::Preview2
  # An `input-stream`: a source with the rule that a failure is reported once and
  # the stream is closed from then on.
  # :nodoc:
  class InputStream
    getter source : Streams::Input

    def initialize(@source : Streams::Input, &@on_close : ->)
      @ended = false
    end

    def self.new(source : Streams::Input) : self
      new(source) { source.close }
    end

    # Up to *length* bytes without waiting, or nil once the stream is closed.
    # An empty result means that nothing is there yet.
    def read(length : UInt64) : Bytes?
      return nil if @ended
      return Bytes.empty if length == 0
      buffer = Bytes.new(Math.min(length, Streams::CHUNK))
      count = begin
        SystemError.translate { @source.try_read(buffer) }
      rescue ex
        @ended = true
        raise ex
      end
      return Bytes.empty unless count
      return buffer[0, count] if count > 0
      @ended = true
      nil
    end

    # Like `#read`, waiting for at least one byte.
    def blocking_read(length : UInt64) : Bytes?
      loop do
        bytes = read(length)
        return bytes if bytes.nil? || !bytes.empty? || length == 0
        @source.block
      end
    end

    def close : Nil
      @on_close.call
    end
  end

  # An `output-stream`, which enforces that guests ask for permission to write.
  # :nodoc:
  class OutputStream
    getter sink : Streams::Output

    # Largest write that needs no permission.
    MAX_BLOCKING_WRITE = 4096

    def initialize(@sink : Streams::Output)
      @ended = false
      @permitted = 0_u64
    end

    # How much may be written, or nil once the stream is closed.
    def check_write : UInt64?
      @permitted = 0_u64
      @permitted = attempt { @sink.room } || return nil
    end

    # Returns false if the stream is closed.
    def write(bytes : Bytes) : Bool
      raise Error::Trap.new("write exceeds what `check-write` permitted") if bytes.size > @permitted
      @permitted -= bytes.size
      !attempt { @sink.write(bytes); true }.nil?
    end

    def flush : Bool
      @permitted = 0_u64
      !attempt { @sink.flush; true }.nil?
    end

    # Writes everything and waits until it is delivered.
    def blocking_write_and_flush(bytes : Bytes) : Bool
      raise Error::Trap.new("cannot write more than #{MAX_BLOCKING_WRITE} bytes at once") if bytes.size > MAX_BLOCKING_WRITE
      @permitted = 0_u64
      !attempt { @sink.write_all(bytes); @sink.deliver; true }.nil?
    end

    def blocking_flush : Bool
      @permitted = 0_u64
      !attempt { @sink.deliver; true }.nil?
    end

    # Moves up to *length* bytes from *source*, waiting for both with *wait*.
    # Returns nil if either stream is closed.
    def splice(source : InputStream, length : UInt64, wait : Bool) : UInt64?
      return check_write && 0_u64 if length == 0
      room = check_write || return nil
      while wait && room == 0
        @sink.block
        room = check_write || return nil
      end
      return 0_u64 if room == 0
      limit = Math.min(length, room)
      bytes = (wait ? source.blocking_read(limit) : source.read(limit)) || return nil
      write(bytes) ? bytes.size.to_u64 : nil
    end

    def close : Nil
      @sink.close
    end

    private def attempt(& : -> T) : T? forall T
      return nil if @ended
      SystemError.translate { yield }
    rescue ex : SystemError
      @ended = true
      # The other side is gone, which is no failure but the end.
      raise ex unless ex.code.pipe?
      nil
    end
  end
end
