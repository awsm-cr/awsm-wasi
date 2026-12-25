require "./resources"

module Awsm::WASI::Preview3
  # :nodoc:
  # `wasi:clocks`.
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
      definition.func("get-resolution") { |call| call.host.config.resolution }
      definition.waiting("wait-for", ->(call : Bindings::Call) { call.u64(0) == 0 }) { |call| wait(call, call.host.config.round_up(call.u64(0))) }
      definition.waiting("wait-until", ->(call : Bindings::Call) { until_instant(call) == 0 }) { |call| wait(call, until_instant(call)) }
    end

    private def system(definition) : Nil
      definition.func("now") { |call| instant(Time.unix_ns(call.host.config.wall_time)) }
      definition.func("get-resolution") { |call| call.host.config.resolution }
    end

    # The host's timezone is not revealed.
    private def timezone(definition) : Nil
      definition.func("iana-id") { |_call| V.none }
      definition.func("utc-offset") { |_call| V.none }
      definition.func("to-debug-string") { |_call| "unknown" }
    end

    # Nanoseconds until the instant in the first argument, 0 if it has passed.
    private def until_instant(call : Bindings::Call) : UInt64
      call.host.config.time_until(call.u64(0), now(call.host))
    end

    private def now(host : Host) : UInt64
      host.config.monotonic_time(host.started)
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
