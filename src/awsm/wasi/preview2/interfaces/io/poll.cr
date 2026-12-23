# Implementation of `wasi:io/poll@0.2.0` and `wasi:io/streams@0.2.0`.
#
# Provides `Pollable` resources and readiness polling functions (`poll_list`,
# `poll_one`, `poll_list_timeout`) for waiting on streams, sockets, and clocks.
#
# ```
# pollable = Awsm::WASI::Preview2::Interfaces::IO.pollable_from_input_stream(1_u32)
# Awsm::WASI::Preview2::Interfaces::IO.poll_one(pollable)
# ```
module Awsm::WASI::Preview2::Interfaces::IO
  # Pollable resource (`wasi:io/poll@0.2.0#pollable`).
  #
  # Represents an asynchronous event source (input stream, output stream,
  # monotonic clock deadline, or socket) that can be checked or waited on
  # for readiness.
  #
  # ```
  # p = Awsm::WASI::Preview2::Interfaces::IO::Pollable.new(
  #   Awsm::WASI::Preview2::Interfaces::IO::Pollable::Type::Clock,
  #   1_u32,
  #   Awsm::WASI::Preview2::Interfaces::Clocks::MonotonicClock.now
  # )
  # p.ready? # => true
  # ```
  class Pollable
    # Underlying resource category associated with a `Pollable`.
    #
    # ```
    # kind = Awsm::WASI::Preview2::Interfaces::IO::Pollable::Type::Clock
    # kind.clock? # => true
    # ```
    enum Type
      InputStream
      OutputStream
      Clock
      Socket
    end

    getter type : Type
    getter handle : UInt32
    getter deadline_ns : UInt64?
    @ready : Bool

    # Creates a new `Pollable` for the given resource `type` and `handle`.
    #
    # - `type`: Kind of underlying resource (`InputStream`, `OutputStream`, `Clock`, `Socket`).
    # - `handle`: Resource handle identifying the event source.
    # - `deadline_ns`: Optional monotonic deadline in nanoseconds (for `Type::Clock`).
    def initialize(@type : Type, @handle : UInt32, @deadline_ns : UInt64? = nil)
      @ready = false
    end

    # Check if the pollable is ready
    def ready? : Bool
      case @type
      when .input_stream?
        # Check if input stream has data available
        # For now, we'll assume streams are always ready
        # TODO: Implement actual stream readiness checking
        true
      when .output_stream?
        # Check if output stream can accept writes
        # For now, we'll assume streams are always ready
        true
      when .clock?
        # Check if clock subscription has triggered
        # First check if marked ready by background fiber
        return true if @ready
        # Also check deadline directly
        if dl = @deadline_ns
          return Clocks::MonotonicClock.now >= dl
        end
        false
      when .socket?
        # Check if socket has data or is ready for I/O
        # TODO: Implement actual socket polling
        true
      else
        false
      end
    end

    # Mark the pollable as ready
    def mark_ready
      @ready = true
    end

    # Reset the ready state
    def reset
      @ready = false
    end

    # Set the deadline (for clock pollables)
    def set_deadline(ns : UInt64)
      @deadline_ns = ns
    end

    # Block until ready (with timeout)
    def block_until_ready(timeout_ns : UInt64? = nil) : Bool
      # If already ready, return immediately
      return true if ready?

      # For clock pollables with a deadline, sleep until deadline
      if @type.clock? && (dl = @deadline_ns)
        now_ns = Clocks::MonotonicClock.now
        if now_ns < dl
          sleep_ns = dl - now_ns
          if timeout_ns && sleep_ns > timeout_ns
            sleep(timeout_ns.nanoseconds)
            return ready?
          else
            sleep(sleep_ns.nanoseconds)
            @ready = true
            return true
          end
        end
        @ready = true
        return true
      end

      # For non-clock pollables, use a simple wait with timeout
      if timeout_ns
        start_time = Time.instant
        loop do
          return true if ready?

          elapsed_ns = (Time.instant - start_time).total_nanoseconds.to_u64
          return false if elapsed_ns >= timeout_ns

          # Sleep briefly instead of busy-waiting
          sleep(1.millisecond)
        end
      else
        # Wait indefinitely with brief sleeps
        loop do
          return true if ready?
          sleep(1.millisecond)
        end
      end
    end
  end

  # Poll a list of pollables
  #
  # Returns indices of ready pollables.
  # Blocks until at least one pollable is ready.
  def self.poll_list(pollables : Array(Pollable)) : Array(UInt32)
    return [] of UInt32 if pollables.empty?

    # Check if any are already ready
    ready_indices = [] of UInt32
    pollables.each_with_index do |pollable, i|
      ready_indices << i.to_u32 if pollable.ready?
    end

    return ready_indices unless ready_indices.empty?

    # Find the earliest clock deadline among pollables
    earliest_deadline_ns : UInt64? = nil
    pollables.each do |pollable|
      if pollable.type.clock? && (dl = pollable.deadline_ns)
        if earliest_deadline_ns.nil? || dl < earliest_deadline_ns.not_nil!
          earliest_deadline_ns = dl
        end
      end
    end

    # If we have a clock deadline, sleep until then instead of spin-waiting
    if earliest_deadline_ns
      now_ns = Clocks::MonotonicClock.now
      if now_ns < earliest_deadline_ns.not_nil!
        sleep_duration = (earliest_deadline_ns.not_nil! - now_ns).nanoseconds
        sleep(sleep_duration)
      end

      # Check again after sleeping
      pollables.each_with_index do |pollable, i|
        ready_indices << i.to_u32 if pollable.ready?
      end
      return ready_indices unless ready_indices.empty?
    end

    # For non-clock pollables, use a brief sleep loop
    loop do
      pollables.each_with_index do |pollable, i|
        if pollable.ready?
          ready_indices << i.to_u32
        end
      end

      return ready_indices unless ready_indices.empty?

      # Sleep briefly instead of busy-waiting
      sleep(1.millisecond)
    end
  end

  # Poll a single pollable
  #
  # Blocks until the pollable is ready.
  def self.poll_one(pollable : Pollable) : Nil
    pollable.block_until_ready
    nil
  end

  # Poll a list of pollables with timeout
  #
  # Returns indices of ready pollables.
  # Returns empty array if timeout expires before any become ready.
  def self.poll_list_timeout(pollables : Array(Pollable), timeout_ns : UInt64) : Array(UInt32)
    return [] of UInt32 if pollables.empty?

    # Check if any are already ready
    ready_indices = [] of UInt32
    pollables.each_with_index do |pollable, i|
      ready_indices << i.to_u32 if pollable.ready?
    end

    return ready_indices unless ready_indices.empty?

    # Find the earliest clock deadline among pollables
    earliest_deadline_ns : UInt64? = nil
    pollables.each do |pollable|
      if pollable.type.clock? && (dl = pollable.deadline_ns)
        if earliest_deadline_ns.nil? || dl < earliest_deadline_ns.not_nil!
          earliest_deadline_ns = dl
        end
      end
    end

    start_time = Time.instant

    # If we have a clock deadline, sleep until min(deadline, timeout)
    if earliest_deadline_ns
      now_ns = Clocks::MonotonicClock.now
      elapsed = (Time.instant - start_time).total_nanoseconds.to_u64
      remaining_timeout = timeout_ns > elapsed ? timeout_ns - elapsed : 0_u64
      if now_ns < earliest_deadline_ns.not_nil!
        sleep_ns = earliest_deadline_ns.not_nil! - now_ns
        sleep_ns = Math.min(sleep_ns, remaining_timeout)
        sleep(sleep_ns.nanoseconds)
      end

      # Check again after sleeping
      pollables.each_with_index do |pollable, i|
        ready_indices << i.to_u32 if pollable.ready?
      end
      return ready_indices unless ready_indices.empty?

      # Check timeout
      elapsed_ns = (Time.instant - start_time).total_nanoseconds.to_u64
      return [] of UInt32 if elapsed_ns >= timeout_ns
    end

    # For non-clock pollables or if deadline hasn't made anything ready
    loop do
      pollables.each_with_index do |pollable, i|
        if pollable.ready?
          ready_indices << i.to_u32
        end
      end

      return ready_indices unless ready_indices.empty?

      # Check timeout
      elapsed_ns = (Time.instant - start_time).total_nanoseconds.to_u64
      return [] of UInt32 if elapsed_ns >= timeout_ns

      # Sleep briefly instead of busy-waiting
      remaining = timeout_ns - elapsed_ns
      sleep_time = Math.min(remaining, 1_000_000_u64) # Max 1ms
      sleep(sleep_time.nanoseconds)
    end
  end

  # Create a pollable from an input stream
  def self.pollable_from_input_stream(stream_handle : UInt32) : Pollable
    Pollable.new(Pollable::Type::InputStream, stream_handle)
  end

  # Create a pollable from an output stream
  def self.pollable_from_output_stream(stream_handle : UInt32) : Pollable
    Pollable.new(Pollable::Type::OutputStream, stream_handle)
  end

  # Create a pollable from a clock subscription
  def self.pollable_from_clock_subscription(clock_handle : UInt32) : Pollable
    Pollable.new(Pollable::Type::Clock, clock_handle)
  end

  # Create a pollable from a socket
  def self.pollable_from_socket(socket_handle : UInt32) : Pollable
    Pollable.new(Pollable::Type::Socket, socket_handle)
  end
end
