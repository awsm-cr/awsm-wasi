# WASI Preview 2: wasi:clocks/monotonic-clock@0.2.0
# Provides access to a monotonic clock for measuring elapsed time

# WASI Preview 2 (`wasi:*@0.2.0`) namespace.
module Awsm::WASI::Preview2
  # WASI Preview 2 interface implementations (`wasi:*@0.2.0`).
  module Interfaces
    # WASI Preview 2 clock interfaces (`wasi:clocks/*@0.2.0`).
    module Clocks
      # Implementation of `wasi:clocks/monotonic-clock@0.2.0`.
      #
      # Provides nanosecond-resolution monotonic timestamps (`Instant`) and
      # pollable timer subscriptions (`subscribe_instant`, `subscribe_duration`).
      #
      # ```
      # t0 = Awsm::WASI::Preview2::Interfaces::Clocks::MonotonicClock.now
      # handle = Awsm::WASI::Preview2::Interfaces::Clocks::MonotonicClock.subscribe_duration(ctx, 1_000_000_u64)
      # ctx.poll([handle])
      # ```
      module MonotonicClock
        alias Instant = UInt64
        alias Duration = UInt64

        EPOCH = Time.instant

        # Returns the current monotonic clock value in nanoseconds since `EPOCH`.
        #
        # Maps to `wasi:clocks/monotonic-clock@0.2.0#now`.
        def self.now : Instant
          (Time.instant - EPOCH).total_nanoseconds.to_u64
        end

        # Returns the practical resolution of the monotonic clock in nanoseconds.
        #
        # Maps to `wasi:clocks/monotonic-clock@0.2.0#resolution`.
        def self.resolution : Duration
          # Most systems have nanosecond resolution, but practical resolution
          # is typically in the microsecond range (1000 ns)
          1000_u64
        end

        # Creates a pollable handle that becomes ready at `when_instant`.
        #
        # Maps to `wasi:clocks/monotonic-clock@0.2.0#subscribe-instant`.
        #
        # - `ctx`: Active `Preview2::Context` that tracks the subscription.
        # - `when_instant`: Target monotonic instant in nanoseconds.
        # Returns the allocated pollable handle (`UInt32`).
        def self.subscribe_instant(ctx : Context, when_instant : Instant) : UInt32
          handle = ctx.allocate_pollable_handle
          subscription = ClockSubscription.subscribe_instant(when_instant, handle)
          ctx.register_clock_subscription(handle, subscription)
          handle
        end

        # Creates a pollable handle that becomes ready after `duration` nanoseconds.
        #
        # Maps to `wasi:clocks/monotonic-clock@0.2.0#subscribe-duration`.
        #
        # - `ctx`: Active `Preview2::Context` that tracks the subscription.
        # - `duration`: Relative delay in nanoseconds.
        # Returns the allocated pollable handle (`UInt32`).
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
