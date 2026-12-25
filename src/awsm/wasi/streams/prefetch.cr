require "./poll"
require "../system_error"

module Awsm::WASI
  # :nodoc:
  # Turns a blocking call that produces items, such as accepting connections,
  # into something a guest can poll. One item is fetched ahead of the guest, and
  # only once it asked.
  class Prefetch(T) < Pollable
    getter signal : Signal = Signal.new

    # *fetch* must fail with an `::IO::Error` after `#close`. *discard* receives
    # an item that arrives too late.
    def initialize(@fetch : -> T, @discard : T -> Nil)
      @lock = Sync::RWLock.new
      @pending = nil.as(T | SystemError | Nil)
      @fetching = false
      @closed = false
    end

    def ready? : Bool
      @lock.write do
        next true if @closed || !@pending.nil?
        start
        false
      end
    end

    # Waits for the next item. Raises when fetching failed or was stopped.
    def take : T
      loop do
        item = try_take
        return item unless item.nil?
        block
      end
    end

    # The next item if there is one.
    def try_take : T?
      item = @lock.write do
        raise SystemError.new(ErrorCode::BadDescriptor) if @closed
        pending, @pending = @pending, nil
        start if pending.nil?
        pending
      end
      item.is_a?(SystemError) ? raise(item) : item
    end

    # Ends waiting. The caller closes whatever *fetch* is blocked on.
    def close : Nil
      item = @lock.write do
        @closed = true
        pending, @pending = @pending, nil
        pending
      end
      @discard.call(item) if item.is_a?(T)
      signal.notify
    end

    private def start : Nil
      return if @fetching
      @fetching = true
      spawn(name: "awsm-wasi-fetch") { fetch_one }
    end

    private def fetch_one : Nil
      item = begin
        SystemError.translate { @fetch.call }
      rescue ex : SystemError
        ex
      end
      late = @lock.write do
        @fetching = false
        @pending = item unless @closed
        @closed
      end
      @discard.call(item) if late && item.is_a?(T)
      signal.notify
    end
  end
end
