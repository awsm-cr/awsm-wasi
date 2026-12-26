require "awsm-component-runtime"
require "./allowance"
require "./config"
require "./streams/input_source"
require "./streams/latch"
require "./streams/output"

module Awsm::WASI
  # The state of one guest component, for WASI 0.2 and 0.3. Attach it to the
  # component's store:
  #
  # ```
  # store = Awsm::Component::Store.new
  # host = store.attach(Awsm::WASI::Host.new(config))
  # begin
  #   linker.instantiate(store, component).call("wasi:cli/run@0.2.0#run")
  # rescue exit : Awsm::WASI::Exit
  #   exit.code
  # ensure
  #   host.close
  # end
  # ```
  class Host
    getter config : Config

    # :nodoc:
    getter stdin : InputSource
    # :nodoc:
    getter stdout : Streams::IOOutput
    # :nodoc:
    getter stderr : Streams::IOOutput
    # :nodoc:
    getter started : Time::Instant = Time.instant

    # :nodoc:
    # The same for the whole life of the guest, as WASI wants.
    getter insecure_seed : {UInt64, UInt64}

    # :nodoc:
    # For work that may outlast the resource it was started with.
    getter leftovers : Allowance

    # :nodoc:
    getter listings : FS::Listings

    @store : Component::Store?

    def initialize(@config : Config = Config.new)
      @config.validate
      @stdin = InputSource.new(@config.stdin)
      @stdout = Streams::IOOutput.new(@config.stdout)
      @stderr = Streams::IOOutput.new(@config.stderr)
      @insecure_seed = {@config.insecure_random.rand(UInt64), @config.insecure_random.rand(UInt64)}
      @handles = Set(Handle).new.compare_by_identity
      @lock = Sync::RWLock.new
      @transfers = Atomic(Int32).new(0)
      @idle = Signal.new
      @leftovers = Allowance.new(@config.max_descriptors)
      @listings = FS::Listings.new(@config.max_listing_memory)
      @closed = false
    end

    # :nodoc:
    # Ready once the guest has to end.
    getter stopped : Latch = Latch.new

    # Makes calls that the guest waits for fail. Closing the store then ends the
    # guest, which it could not while the guest waits in a call.
    def stop : Nil
      @stopped.open
    end

    # Longest wait for data in transit when closing.
    private LINGER = 5.seconds

    # Closes everything the guest left open, and its store if there still are
    # transfers for it. Waits a few seconds at most for what the guest wrote to
    # reach its destination.
    def close : Nil
      stop
      @lock.read { @store }.try(&.close)
      handles = @lock.write do
        @closed = true
        @handles.to_a.tap { @handles.clear }
      end
      handles.each(&.close)
      @stdin.close
      settle(LINGER)
    end

    # :nodoc:
    # Waits until no transfer is running, for at most *limit*.
    def settle(limit : Time::Span) : Nil
      settle(DeadlinePollable.new(Time.instant + limit))
    end

    # :nodoc:
    # Waits until no transfer is running or *interrupt* is ready.
    def settle(interrupt : Pollable) : Nil
      Pollable.wait([Idle.new(self), interrupt] of Pollable)
    end

    # Transfers, and calls in progress, there may be for each resource the guest
    # may hold.
    private OPERATIONS_PER_RESOURCE = 4

    # :nodoc:
    # Runs a transfer between the guest and the host on a fiber of its own.
    # Bounds how many the guest can cause at once.
    def transfer(store : Component::Store, &work : ->) : Nil
      @lock.write { @store = store }
      if @transfers.add(1) >= @config.max_descriptors * OPERATIONS_PER_RESOURCE
        @transfers.sub(1)
        raise SystemError.new(ErrorCode::TooManyFiles, "the guest has too many streams in use")
      end
      spawn(name: "awsm-wasi-transfer") do
        work.call
      rescue Component::LockedDown
        # The guest is gone, and with it whoever would learn the outcome.
      ensure
        @transfers.sub(1)
        @idle.notify
      end
    end

    # Ready when no transfer is running.
    private class Idle < Pollable
      def initialize(@host : Host)
      end

      def ready? : Bool
        !@host.transferring?
      end

      def signal : Signal?
        @host.idle
      end
    end

    protected getter idle : Signal

    protected def transferring? : Bool
      @transfers.get > 0
    end

    # :nodoc:
    # Counts an object given to the guest, and closes it with the host. That may have
    # happened already, if it took long to get the object.
    def track(object : T) : HandleTo(T) forall T
      handle = HandleTo(T).new(self, object)
      closed = @lock.write do
        next true if @closed
        next false if @handles.size >= @config.max_descriptors
        @handles << handle
        nil
      end
      return handle if closed.nil?
      handle.close
      raise Component::LockedDown.new if closed
      raise SystemError.new(ErrorCode::TooManyFiles, "the guest holds too many resources")
    end

    # :nodoc:
    def forget(handle : Handle) : Nil
      @lock.write { @handles.delete(handle) }
    end

    # :nodoc:
    # Bounds how many calls the guest may have in progress, since each takes a
    # fiber.
    def check_operations(store : Component::Store) : Nil
      return if store.host_operations < @config.max_descriptors * OPERATIONS_PER_RESOURCE
      raise Error::Trap.new("the guest has too many calls in progress")
    end

    # :nodoc:
    # An object in the hands of the guest.
    abstract class Handle
      @children = Atomic(Int32).new(0)

      abstract def close : Nil

      # Counts an object that uses this one and must be dropped before it.
      def adopt : self
        @children.add(1)
        self
      end

      # Ends what `#adopt` began.
      def disown : Nil
        @children.sub(1)
      end

      # Closes the object because the guest dropped it.
      def drop : Nil
        raise Error::Trap.new("resource is still in use by a pollable made from it") if @children.get > 0
        close
      end
    end

    # :nodoc:
    class HandleTo(T) < Handle
      getter object : T

      def initialize(@host : Host, @object : T)
        @closed = Atomic(Bool).new(false)
      end

      # Ends tracking without closing the object.
      def detach : T
        @host.forget(self)
        @object
      end

      def close : Nil
        return if @closed.swap(true)
        object = detach
        SystemError.translate { object.close } if object.responds_to?(:close)
      rescue SystemError
        # Nobody is left to report a failed close to.
      end
    end
  end

  # :nodoc:
  # A WASI resource type backed by host objects of type `T`, which are closed when
  # the guest drops their last handle.
  class ResourceKind(T)
    getter type : Component::HostResource(Host::HandleTo(T))

    def initialize(name : String)
      @type = Component::HostResource(Host::HandleTo(T)).new(name, &.drop)
    end

    # A new handle to *object* for the guest.
    def own(host : Host, object : T) : Component::Resource
      @type.own(host.track(object))
    end

    # The object behind a handle from the guest.
    def get(value : Component::Value) : T
      handle(value).object
    end

    # What keeps track of the object behind a handle from the guest.
    def handle(value : Component::Value) : Host::HandleTo(T)
      @type.get(value)
    end

    # The object behind an owned handle that the guest gave up, which now
    # belongs to the caller.
    def take(value : Component::Value) : T
      @type.take(value).detach
    end
  end
end
