module Awsm::WASI::Preview1
  # :nodoc:
  module Poll
    private MAX_SUBSCRIPTIONS = 4096_u32
    private EVENT_SIZE        =       32

    private enum EventType : UInt8
      Clock
      Read
      Write
    end

    # One subscription, already failed when *errno* is set.
    private record Subscription, userdata : UInt64, type : EventType, pollable : Pollable,
      descriptor : Descriptor? = nil, errno : Errno = Errno::Success

    def poll_oneoff(subscriptions : UInt32, events : UInt32, count : UInt32, nevents : UInt32) : Nil
      raise CallError.new(Errno::Invalid) if count == 0 || count > MAX_SUBSCRIPTIONS
      size = snapshot.unstable? ? 56_u32 : 48_u32
      memory.check(subscriptions, count.to_u64 * size)
      memory.check(events, count.to_u64 * EVENT_SIZE)
      entries = Array(Subscription).new(count.to_i32) { |index| subscription(subscriptions + index * size) }
      ready = Pollable.wait(entries.map(&.pollable))
      ready.each_with_index do |index, position|
        memory.write(events + position * EVENT_SIZE, encode_event(entries[index]))
      end
      memory.write(nevents, ready.size.to_u32)
    end

    private def subscription(address : UInt32) : Subscription
      userdata = memory.read(UInt64, address)
      type = EventType.from_value?(memory.read(UInt8, address + 8)) || raise CallError.new(Errno::Invalid)
      begin
        return Subscription.new(userdata, type, clock_pollable(address + 16)) if type.clock?
        descriptor = context.descriptor(memory.read(UInt32, address + 16))
        require_rights(descriptor, Rights::PollFdReadwrite)
        pollable = type.read? ? descriptor.readable : descriptor.writable
        Subscription.new(userdata, type, pollable, descriptor)
      rescue ex : CallError
        # A bad subscription is reported as its own event, not as a failed call.
        Subscription.new(userdata, type, ReadyPollable.new, errno: ex.errno)
      end
    end

    private def clock_pollable(address : UInt32) : Pollable
      # `wasi_unstable` has an extra 64-bit identifier in front.
      address += 8 if snapshot.unstable?
      clock = clock(memory.read(UInt32, address))
      timeout = memory.read(UInt64, address + 8)
      flags = memory.read(UInt16, address + 24)
      raise CallError.new(Errno::Invalid) if flags > 1
      if flags == 1
        current = now(clock)
        timeout = timeout > current ? timeout - current : 0_u64
      end
      DeadlinePollable.after(timeout)
    end

    private def encode_event(subscription : Subscription) : Bytes
      event = Bytes.new(EVENT_SIZE)
      format = ::IO::ByteFormat::LittleEndian
      format.encode(subscription.userdata, event)
      format.encode(subscription.errno.value, event + 8)
      event[10] = subscription.type.value
      if subscription.type.read? && (descriptor = subscription.descriptor)
        format.encode(descriptor.readable_bytes, event + 16)
      end
      event
    end
  end
end
