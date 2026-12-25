require "./resources"

module Awsm::WASI::Preview2
  # :nodoc:
  # `wasi:clocks`.
  module ClockInterfaces
    extend self

    def define(linker : Component::Linker) : Nil
      linker.interface("wasi:clocks/monotonic-clock@#{VERSION}") { |interface| monotonic(Bindings::Definition.new(interface)) }
      linker.interface("wasi:clocks/wall-clock@#{VERSION}") { |interface| wall(Bindings::Definition.new(interface)) }
      linker.interface("wasi:clocks/timezone@#{VERSION}") { |interface| timezone(Bindings::Definition.new(interface)) }
    end

    private def monotonic(definition) : Nil
      definition.resource("pollable", Resources::POLLABLE)
      definition.func("now") { |call| now(call.host) }
      definition.func("resolution") { |_call| 1_u64 }
      definition.func("subscribe-duration") do |call|
        Resources::POLLABLE.own(call.host, DeadlinePollable.after(call.u64(0)).as(Pollable))
      end
      definition.func("subscribe-instant") do |call|
        target, current = call.u64(0), now(call.host)
        Resources::POLLABLE.own(call.host, DeadlinePollable.after(target > current ? target - current : 0_u64).as(Pollable))
      end
    end

    private def wall(definition) : Nil
      definition.func("now") do |call|
        nanoseconds = call.host.config.wall_clock.call.to_unix_ns
        # Before 1970 there is no time in WASI 0.2.
        datetime(Math.max(nanoseconds, 0_i128))
      end
      definition.func("resolution") { |_call| datetime(1000_i128) }
    end

    # The host's timezone is not revealed. WASI wants UTC in this case.
    private def timezone(definition) : Nil
      definition.func("display") do |_call|
        V.record({"utc-offset" => 0, "name" => "UTC", "in-daylight-saving-time" => false} of String => Value)
      end
      definition.func("utc-offset") { |_call| 0 }
    end

    private def now(host : Host) : UInt64
      (Time.instant - host.started).total_nanoseconds.to_u64
    end

    private def datetime(nanoseconds : Int128) : Value
      seconds, rest = nanoseconds.divmod(1_000_000_000)
      V.record({"seconds" => seconds.to_u64, "nanoseconds" => rest.to_u32} of String => Value)
    end
  end
end
