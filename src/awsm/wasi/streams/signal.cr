require "sync/rw_lock"

module Awsm::WASI
  # :nodoc:
  # Wakes fibers waiting for a state change. It carries no state itself:
  # waiters subscribe, re-check their condition, then block.
  class Signal
    alias Waiter = Channel(Nil)

    # A channel that remembers one pending wake-up.
    def self.waiter : Waiter
      Waiter.new(1)
    end

    def initialize
      @lock = Sync::RWLock.new
      @waiters = [] of Waiter
    end

    def subscribe(waiter : Waiter) : Nil
      @lock.write { @waiters << waiter }
    end

    def unsubscribe(waiter : Waiter) : Nil
      @lock.write { @waiters.reject!(&.same?(waiter)) }
    end

    # Wakes every current subscriber.
    def notify : Nil
      waiters = @lock.read { @waiters.dup }
      waiters.each do |waiter|
        select
        when waiter.send(nil)
        else
          # A wake-up is already pending.
        end
      end
    end

    # Blocks the fiber until the block returns true.
    def wait_until(& : -> Bool) : Nil
      return if yield
      waiter = Signal.waiter
      subscribe(waiter)
      begin
        loop do
          return if yield
          waiter.receive
        end
      ensure
        unsubscribe(waiter)
      end
    end
  end
end
