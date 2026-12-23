# WASI Preview 2: wasi:clocks/monotonic-clock@0.2.0
# Provides access to a monotonic clock for measuring elapsed time

module Awsm::WASI::Preview2
  module Interfaces
    module Clocks
      # Monotonic clock interface
      # Time values are in nanoseconds
      module MonotonicClock
        alias Instant = UInt64
        alias Duration = UInt64

        EPOCH = Time.instant

        # Read the current value of the clock
        # Returns nanoseconds since an arbitrary epoch
        def self.now : Instant
          (Time.instant - EPOCH).total_nanoseconds.to_u64
        end

        # Query the resolution of the clock
        # Returns the minimum time interval that can be measured
        def self.resolution : Duration
          # Most systems have nanosecond resolution, but practical resolution
          # is typically in the microsecond range (1000 ns)
          1000_u64
        end

        # Subscribe to an instant in time
        # This would be used with wasi:io/poll for async operations
        # Returns a pollable handle that becomes ready at the specified time
        # Note: The context must track this subscription
        def self.subscribe_instant(ctx : Context, when_instant : Instant) : UInt32
          handle = ctx.allocate_pollable_handle
          subscription = ClockSubscription.subscribe_instant(when_instant, handle)
          ctx.register_clock_subscription(handle, subscription)
          handle
        end

        # Subscribe to a duration from now
        # This would be used with wasi:io/poll for async operations
        # Returns a pollable handle that becomes ready after the specified duration
        def self.subscribe_duration(ctx : Context, duration : Duration) : UInt32
          handle = ctx.allocate_pollable_handle
          subscription = ClockSubscription.subscribe_duration(duration, handle)
          ctx.register_clock_subscription(handle, subscription)
          handle
        end
      end
    end
  end
end
