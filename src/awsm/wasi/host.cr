require "awsm-component-runtime"
require "./config"
require "./streams/input_source"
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

    # The same for the whole life of the guest, as WASI wants.
    # :nodoc:
    getter insecure_seed : {UInt64, UInt64}

    def initialize(@config : Config = Config.new)
      @config.validate
      @stdin = InputSource.new(@config.stdin)
      @stdout = Streams::IOOutput.new(@config.stdout)
      @stderr = Streams::IOOutput.new(@config.stderr)
      @insecure_seed = {@config.insecure_random.rand(UInt64), @config.insecure_random.rand(UInt64)}
      @handles = Set(Handle).new.compare_by_identity
      @lock = Sync::RWLock.new
    end

    # Closes everything the guest left open.
    def close : Nil
      handles = @lock.write { @handles.to_a.tap { @handles.clear } }
      handles.each(&.close)
    end

    # Counts an object given to the guest, and closes it with the host.
    # :nodoc:
    def track(object : T) : HandleTo(T) forall T
      handle = HandleTo(T).new(self, object)
      full = @lock.write do
        next true if @handles.size >= @config.max_descriptors
        @handles << handle
        false
      end
      return handle unless full
      handle.close
      raise SystemError.new(ErrorCode::TooManyFiles, "the guest holds too many resources")
    end

    # :nodoc:
    def forget(handle : Handle) : Nil
      @lock.write { @handles.delete(handle) }
    end

    # An object in the hands of the guest.
    # :nodoc:
    abstract class Handle
      abstract def close : Nil
    end

    # :nodoc:
    class HandleTo(T) < Handle
      getter object : T

      def initialize(@host : Host, @object : T)
      end

      # Ends tracking without closing the object.
      def detach : T
        @host.forget(self)
        @object
      end

      def close : Nil
        object = detach
        SystemError.translate { object.close } if object.responds_to?(:close)
      rescue SystemError
        # Nobody is left to report a failed close to.
      end
    end
  end

  # A WASI resource type backed by host objects of type `T`, which are closed when
  # the guest drops their last handle.
  # :nodoc:
  class ResourceKind(T)
    getter type : Component::HostResource(Host::HandleTo(T))

    def initialize(name : String)
      @type = Component::HostResource(Host::HandleTo(T)).new(name, &.close)
    end

    # A new handle to *object* for the guest.
    def own(host : Host, object : T) : Component::Resource
      @type.own(host.track(object))
    end

    # The object behind a handle from the guest.
    def get(value : Component::Value) : T
      @type.get(value).object
    end

    # The object behind an owned handle that the guest gave up, which now
    # belongs to the caller.
    def take(value : Component::Value) : T
      @type.take(value).detach
    end
  end
end
