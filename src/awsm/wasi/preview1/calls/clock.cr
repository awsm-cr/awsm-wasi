module Awsm::WASI::Preview1
  # The `clockid` enumeration, in ABI order.
  enum ClockId : UInt32
    Realtime
    Monotonic
    ProcessCputime
    ThreadCputime
  end

  # :nodoc:
  module Clock
    def clock_res_get(id : UInt32, resolution : UInt32) : Nil
      nanoseconds = clock(id).realtime? ? 1000_u64 : 1_u64
      memory.write(resolution, nanoseconds)
    end

    def clock_time_get(id : UInt32, precision : UInt64, time : UInt32) : Nil
      memory.write(time, now(clock(id)))
    end

    # CPU-time clocks would expose the whole host process, so they are
    # reported as unsupported, for which the specification prescribes `inval`.
    protected def clock(id : UInt32) : ClockId
      clock = ClockId.from_value?(id)
      raise CallError.new(Errno::Invalid) unless clock && (clock.realtime? || clock.monotonic?)
      clock
    end

    protected def now(clock : ClockId) : UInt64
      if clock.realtime?
        nanoseconds = context.config.wall_clock.call.to_unix_ns
        raise CallError.new(Errno::Overflow) unless 0 <= nanoseconds <= UInt64::MAX
        nanoseconds.to_u64
      else
        (Time.instant - context.started).total_nanoseconds.to_u64
      end
    end
  end
end
