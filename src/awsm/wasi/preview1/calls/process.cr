module Awsm::WASI::Preview1
  # :nodoc:
  module Process
    # Signals whose default action does not terminate a process:
    # none, chld, cont, urg and winch.
    IGNORED_SIGNALS = {0_u32, 16_u32, 17_u32, 22_u32, 27_u32}
    LAST_SIGNAL     = 30_u32

    private RANDOM_CHUNK = 65_536

    def proc_exit(code : UInt32) : NoReturn
      raise Exit.new(code)
    end

    # Applies the signal's default action. Terminating signals end the guest
    # with the conventional exit code 128 + signal.
    def proc_raise(signal : UInt32) : Nil
      raise CallError.new(Errno::Invalid) if signal > LAST_SIGNAL
      raise Exit.new(128_u32 + signal) unless IGNORED_SIGNALS.includes?(signal)
    end

    def sched_yield : Nil
      Fiber.yield
    end

    def random_get(buffer : UInt32, length : UInt32) : Nil
      memory.check(buffer, length)
      chunk = Bytes.new(Math.min(length, RANDOM_CHUNK))
      address, remaining = buffer.to_u64, length
      while remaining > 0
        part = chunk[0, Math.min(remaining, chunk.size)]
        context.config.secure_random.random_bytes(part)
        memory.write(address.to_u32, part)
        address += part.size
        remaining -= part.size
        # There can be gigabytes to fill.
        Fiber.yield if remaining > 0
      end
    end
  end
end
