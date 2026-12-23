module Awsm::WASI::Preview3
  # WASI 0.3 Clocks interfaces:
  # - `wasi:clocks/monotonic-clock@0.3.0` (with native async `wait-until` / `wait-for`)
  # - `wasi:clocks/wall-clock@0.3.0`
  module Clocks
    alias Instant = UInt64
    alias Duration = UInt64

    struct Datetime
      getter seconds : UInt64
      getter nanoseconds : UInt32

      def initialize(@seconds : UInt64, @nanoseconds : UInt32)
      end
    end

    module MonotonicClock
      EPOCH = Time.instant

      def self.now : Instant
        (Time.instant - EPOCH).total_nanoseconds.to_u64
      end

      def self.get_resolution : Duration
        1000_u64
      end

      # WASI 0.3 `async func wait-until(when: instant)`
      # Yields the current Crystal Fiber without busy-waiting until `when_instant`.
      def self.wait_until(when_instant : Instant) : Nil
        current = now
        if when_instant > current
          sleep((when_instant - current).nanoseconds)
        end
      end

      # WASI 0.3 `async func wait-for(how-long: duration)`
      # Yields the current Crystal Fiber without busy-waiting for `duration` ns.
      def self.wait_for(duration : Duration) : Nil
        sleep(duration.nanoseconds) if duration > 0
      end
    end

    module WallClock
      def self.now : Datetime
        t = Time.utc
        Datetime.new(t.to_unix.to_u64, t.nanosecond.to_u32)
      end

      def self.get_resolution : Datetime
        Datetime.new(0_u64, 1000_u32)
      end
    end
  end
end
