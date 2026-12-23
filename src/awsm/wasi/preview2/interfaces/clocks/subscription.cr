require "./monotonic_clock"
require "../io/poll"

# WASI Preview 2 clock interfaces (`wasi:clocks/*@0.2.0`).
module Awsm::WASI::Preview2::Interfaces::Clocks
  # Pollable clock subscription backing `wasi:clocks/monotonic-clock@0.2.0`
  # `subscribe-instant` and `subscribe-duration`.
  #
  # Pairs a monotonic trigger deadline with an `IO::Pollable` so `wasi:io/poll@0.2.0`
  # can sleep directly until the deadline expires.
  #
  # ```
  # sub = Awsm::WASI::Preview2::Interfaces::Clocks::ClockSubscription.subscribe_duration(1_000_000_u64, 1_u32)
  # sub.pollable.block_until_ready
  # sub.triggered? # => true
  # ```
  class ClockSubscription
    alias Instant = MonotonicClock::Instant
    alias Duration = MonotonicClock::Duration

    @trigger_time : Instant
    @pollable : IO::Pollable

    # Create a subscription for a specific instant in time
    def self.subscribe_instant(when_instant : Instant, handle : UInt32) : ClockSubscription
      new(when_instant, handle)
    end

    # Create a subscription for a duration from now
    def self.subscribe_duration(duration : Duration, handle : UInt32) : ClockSubscription
      trigger_time = MonotonicClock.now + duration
      new(trigger_time, handle)
    end

    private def initialize(@trigger_time : Instant, handle : UInt32)
      # Create a clock pollable with the deadline set
      # This allows poll_list to sleep directly to the deadline
      # instead of relying on a background fiber
      @pollable = IO::Pollable.new(IO::Pollable::Type::Clock, handle, @trigger_time)
    end

    getter pollable : IO::Pollable

    # Check if the subscription has been triggered
    def triggered? : Bool
      MonotonicClock.now >= @trigger_time
    end
  end
end
