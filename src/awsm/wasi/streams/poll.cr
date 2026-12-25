require "./signal"

module Awsm::WASI
  # Something a guest can wait on.
  abstract class Pollable
    # Whether waiting would return immediately. Must not block.
    abstract def ready? : Bool

    # Notified whenever `#ready?` may have become true, if that can happen
    # other than by reaching `#deadline`.
    def signal : Signal?
      nil
    end

    # Monotonic instant at which `#ready?` becomes true by itself.
    def deadline : Time::Instant?
      nil
    end

    # Blocks the calling fiber until ready. Raises `Component::LockedDown` if
    # *interrupt* is ready first.
    def block(interrupt : Pollable? = nil) : Nil
      Pollable.wait([self] of Pollable, interrupt)
    end

    # Like the other overload, but raises `Component::LockedDown` if *interrupt*
    # is ready first.
    def self.wait(pollables : Array(Pollable), interrupt : Pollable?) : Array(Int32)
      return wait(pollables) unless interrupt
      ready = wait([interrupt] + pollables)
      raise Component::LockedDown.new if ready.first == 0
      ready.map(&.pred)
    end

    # Longest single sleep; longer deadlines are reached by sleeping again.
    private MAX_SLEEP = 1.day

    # Blocks the calling fiber until at least one entry is ready and returns
    # the indices of all ready entries.
    def self.wait(pollables : Array(Pollable)) : Array(Int32)
      ready = ready_indices(pollables)
      unless ready.empty?
        # Somebody who polls in a loop must not keep others from getting ready.
        Fiber.yield
        return ready
      end
      waiter = Signal.waiter
      signals = pollables.compact_map(&.signal)
      signals.each(&.subscribe(waiter))
      begin
        deadline = pollables.compact_map(&.deadline).min?
        loop do
          ready = ready_indices(pollables)
          return ready unless ready.empty?
          pause(waiter, deadline)
        end
      ensure
        signals.each(&.unsubscribe(waiter))
      end
    end

    private def self.pause(waiter : Signal::Waiter, deadline : Time::Instant?) : Nil
      if deadline
        remaining = (deadline - Time.instant).clamp(Time::Span.zero, MAX_SLEEP)
        select
        when waiter.receive
        when timeout(remaining)
        end
      else
        waiter.receive
      end
    end

    private def self.ready_indices(pollables : Array(Pollable)) : Array(Int32)
      indices = [] of Int32
      pollables.each_with_index { |pollable, index| indices << index if pollable.ready? }
      indices
    end
  end

  # Always ready, for resources that never make a caller wait.
  class ReadyPollable < Pollable
    def ready? : Bool
      true
    end
  end

  # Ready once the monotonic clock reaches *deadline*; never when it is nil,
  # which stands for an instant beyond the host clock's range.
  class DeadlinePollable < Pollable
    getter deadline : Time::Instant?

    def initialize(@deadline : Time::Instant?)
    end

    def ready? : Bool
      @deadline.try { |deadline| Time.instant >= deadline } || false
    end

    # A deadline *nanoseconds* from now.
    def self.after(nanoseconds : UInt64) : DeadlinePollable
      # Beyond the host's range (centuries), so it cannot be reached anyway.
      return new(nil) if nanoseconds > Int64::MAX // 2
      new(Time.instant + nanoseconds.to_i64.nanoseconds)
    end
  end
end
