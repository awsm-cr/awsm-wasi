require "./resources"

module Awsm::WASI::Preview3
  # `wasi:clocks`.
  # :nodoc:
  module ClockInterfaces
    extend self

    def define(linker : Component::Linker) : Nil
      # Only has a type, but guests may import it all the same.
      linker.interface("wasi:clocks/types@#{VERSION}") { }
      linker.interface("wasi:clocks/monotonic-clock@#{VERSION}") { |interface| monotonic(Bindings::Definition.new(interface)) }
      linker.interface("wasi:clocks/system-clock@#{VERSION}") { |interface| system(Bindings::Definition.new(interface)) }
      linker.interface("wasi:clocks/timezone@#{VERSION}") { |interface| timezone(Bindings::Definition.new(interface)) }
    end

    # Encodes an `instant`.
    def instant(time : Time) : Value
      V.record({"seconds" => time.to_unix, "nanoseconds" => time.nanosecond.to_u32} of String => Value)
    end

    private def monotonic(definition) : Nil
      definition.func("now") { |call| now(call.host) }
      definition.func("get-resolution") { |_call| 1_u64 }
      definition.waiting("wait-for", ->(call : Bindings::Call) { call.u64(0) == 0 }) { |call| wait(call, call.u64(0)) }
      definition.waiting("wait-until", ->(call : Bindings::Call) { until_instant(call) == 0 }) { |call| wait(call, until_instant(call)) }
    end

    private def system(definition) : Nil
      definition.func("now") { |call| instant(call.host.config.wall_clock.call) }
      definition.func("get-resolution") { |_call| 1000_u64 }
    end

    # The host's timezone is not revealed.
    private def timezone(definition) : Nil
      definition.func("iana-id") { |_call| V.none }
      definition.func("utc-offset") { |_call| V.none }
      definition.func("to-debug-string") { |_call| "unknown" }
    end

    # Nanoseconds until the instant in the first argument, 0 if it has passed.
    private def until_instant(call : Bindings::Call) : UInt64
      target, current = call.u64(0), now(call.host)
      target > current ? target - current : 0_u64
    end

    private def now(host : Host) : UInt64
      (Time.instant - host.started).total_nanoseconds.to_u64
    end

    # How often a waiting call checks whether anyone still waits for it.
    private CHECK_INTERVAL = 1.second

    private def wait(call : Bindings::Call, nanoseconds : UInt64) : Nil
      deadline = DeadlinePollable.after(nanoseconds)
      until deadline.ready? || call.caller.cancelled? || call.store.locked_down?
        Pollable.wait([deadline, DeadlinePollable.new(Time.instant + CHECK_INTERVAL)] of Pollable)
      end
    end
  end
end
