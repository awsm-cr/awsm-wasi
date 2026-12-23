require "./monotonic_clock"
require "../io/poll"

module Awsm::WASI::Preview2::Interfaces::Clocks
  # Clock subscription for polling
  #
  # Allows waiting for a specific time or duration using wasi:io/poll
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
