# WASI Preview 3 (`wasi:*@0.3.0`) fiber-native async component model implementation.
module Awsm::WASI::Preview3
  # WASI 0.3 Clocks interfaces:
  # - `wasi:clocks/monotonic-clock@0.3.0` (with native async `wait-until` / `wait-for`)
  # - `wasi:clocks/wall-clock@0.3.0`
  #
  # ```
  # t0 = Awsm::WASI::Preview3::Clocks::MonotonicClock.now
  # Awsm::WASI::Preview3::Clocks::MonotonicClock.wait_for(1_000_000_u64)
  # ```
  module Clocks
    alias Instant = UInt64
    alias Duration = UInt64

    # Wall-clock timestamp (`wasi:clocks/wall-clock@0.3.0#datetime`).
    #
    # ```
    # dt = Awsm::WASI::Preview3::Clocks::WallClock.now
    # dt.seconds
    # ```
    struct Datetime
      getter seconds : UInt64
      getter nanoseconds : UInt32

      # Creates a `Datetime` from Unix `seconds` and sub-second `nanoseconds`.
      #
      # - `seconds`: Whole seconds since Unix epoch.
      # - `nanoseconds`: Sub-second nanoseconds (`0..999_999_999`).
      def initialize(@seconds : UInt64, @nanoseconds : UInt32)
      end
    end

    # Implementation of `wasi:clocks/monotonic-clock@0.3.0`.
    #
    # Replaces WASI 0.2 pollable subscriptions with fiber-native async
    # `wait_until` and `wait_for` helpers.
    #
    # ```
    # now = Awsm::WASI::Preview3::Clocks::MonotonicClock.now
    # Awsm::WASI::Preview3::Clocks::MonotonicClock.wait_until(now + 1_000_000_u64)
    # ```
    module MonotonicClock
      EPOCH = Time.instant

      # Returns the current monotonic timestamp in nanoseconds since `EPOCH`.
      #
      # Maps to `wasi:clocks/monotonic-clock@0.3.0#now`.
      def self.now : Instant
        (Time.instant - EPOCH).total_nanoseconds.to_u64
      end

      # Returns the clock resolution in nanoseconds.
      #
      # Maps to `wasi:clocks/monotonic-clock@0.3.0#get-resolution`.
      def self.get_resolution : Duration
        1000_u64
      end

      # Yields the current Crystal Fiber without busy-waiting until `when_instant`.
      #
      # Maps to `wasi:clocks/monotonic-clock@0.3.0`: `async func wait-until(when: instant)`.
      #
      # - `when_instant`: Target monotonic instant in nanoseconds.
      def self.wait_until(when_instant : Instant) : Nil
        current = now
        if when_instant > current
          sleep((when_instant - current).nanoseconds)
        end
      end

      # Yields the current Crystal Fiber without busy-waiting for `duration` nanoseconds.
      #
      # Maps to `wasi:clocks/monotonic-clock@0.3.0`: `async func wait-for(how-long: duration)`.
      #
      # - `duration`: Relative sleep duration in nanoseconds.
      def self.wait_for(duration : Duration) : Nil
        sleep(duration.nanoseconds) if duration > 0
      end
    end

    # Implementation of `wasi:clocks/wall-clock@0.3.0`.
    #
    # ```
    # now = Awsm::WASI::Preview3::Clocks::WallClock.now
    # res = Awsm::WASI::Preview3::Clocks::WallClock.get_resolution
    # ```
    module WallClock
      # Returns the current UTC wall-clock time as a `Datetime`.
      #
      # Maps to `wasi:clocks/wall-clock@0.3.0#now`.
      def self.now : Datetime
        t = Time.utc
        Datetime.new(t.to_unix.to_u64, t.nanosecond.to_u32)
      end

      # Returns the practical resolution of the wall clock as a `Datetime`.
      #
      # Maps to `wasi:clocks/wall-clock@0.3.0#get-resolution`.
      def self.get_resolution : Datetime
        Datetime.new(0_u64, 1000_u32)
      end
    end
  end
end
