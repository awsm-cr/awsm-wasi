require "../host"

module Awsm::WASI
  # :nodoc:
  # What the component bindings of WASI 0.2 and 0.3 have in common.
  module Bindings
    alias Value = Component::Value
    alias V = Component::V

    # A call from a guest, with typed access to its arguments.
    struct Call
      getter caller : Component::Caller
      getter args : Array(Value)

      def initialize(@caller, @args)
      end

      def host : Host
        @caller.data(Host)
      end

      def store : Component::Store
        @caller.store
      end

      def [](index : Int32) : Value
        @args[index]
      end

      {% for name, type in {string: String, bool: Bool, u8: UInt8, u16: UInt16, u32: UInt32, u64: UInt64} %}
        def {{name.id}}(index : Int32) : {{type}}
          @args[index].as({{type}})
        end
      {% end %}

      def bytes(index : Int32) : Bytes
        @args[index].as(Bytes)
      end

      def list(index : Int32) : Component::Values::List
        @args[index].as(Component::Values::List)
      end

      def reader(index : Int32) : Component::StreamReader
        @args[index].as(Component::StreamReader)
      end

      # The value of an `option`.
      def option(index : Int32) : Value?
        @args[index].as(Component::Values::Option).value
      end

      def flag?(index : Int32, label : String) : Bool
        @args[index].as(Component::Values::Flags).includes?(label)
      end

      def enum(index : Int32) : String
        @args[index].as(Component::Values::Enum).name
      end
    end

    alias Body = Call -> Value?

    # Defines the functions of one interface.
    class Definition
      # *error* turns failures into the error type of the interface.
      def initialize(@interface : Component::Linker::Interface, @error : SystemError -> Value? = ->(ex : SystemError) : Value? { raise ex })
      end

      def resource(name : String, kind : ResourceKind) : Nil
        @interface.resource(name, kind.type)
      end

      # A function that returns at once.
      def func(name : String, &body : Body) : Nil
        @interface.func(name) { |caller, args| infallible { body.call(Call.new(caller, args)) } }
      end

      # A function that may wait, during which other tasks of the guest proceed
      # if it is imported as `async`. *immediate* tells for which calls it does not.
      def waiting(name : String, immediate : (Call -> Bool)? = nil, &body : Body) : Nil
        concurrent(name, immediate) { |caller, args| infallible { body.call(Call.new(caller, args)) } }
      end

      # Like `#func`, returning the block's value as the `ok` of a `result` and
      # failures as its `err`.
      def fallible(name : String, &body : Body) : Nil
        @interface.func(name) { |caller, args| outcome { body.call(Call.new(caller, args)) } }
      end

      # Like `#waiting` and `#fallible`.
      def waiting_fallible(name : String, &body : Body) : Nil
        concurrent(name) { |caller, args| outcome { body.call(Call.new(caller, args)) } }
      end

      # The `err` for a failure.
      def error(ex : SystemError) : Value?
        @error.call(ex)
      end

      private def concurrent(name : String, immediate : (Call -> Bool)? = nil, &block : Component::HostFunction::Block) : Nil
        check = ->(caller : Component::Caller, args : Array(Value)) do
          call = Call.new(caller, args)
          call.host.check_operations(call.store)
          immediate.try(&.call(call)) || false
        end
        @interface.concurrent_func(name, immediate: check, &block)
      end

      # The guest has no way to learn about a failure, so it ends.
      private def infallible(& : -> Value?) : Value?
        SystemError.translate { yield }
      rescue ex : SystemError
        raise Error::Trap.new(ex.message)
      end

      private def outcome(& : -> Value?) : Value
        V.ok(SystemError.translate { yield })
      rescue ex : SystemError
        V.error(@error.call(ex))
      end
    end
  end
end
