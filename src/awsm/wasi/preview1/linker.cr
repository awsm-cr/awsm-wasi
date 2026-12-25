require "awsm-runtime"
require "./calls"

module Awsm::WASI::Preview1
  # Import module names served by `.link`.
  MODULE          = "wasi_snapshot_preview1"
  UNSTABLE_MODULE = "wasi_unstable"

  # Registers every preview1 function in *linker*, backed by *context*.
  # Modules built against the older `wasi_unstable` interface work too.
  #
  # ```
  # config = Awsm::WASI::Config.new
  # config.stdout = STDOUT
  # context = Awsm::WASI::Preview1::Context.new(config)
  # linker = Awsm::Runtime::Linker.new
  # Awsm::WASI::Preview1.link(linker, context)
  # begin
  #   Awsm::Runtime::ModuleInstance.new(Awsm::Runtime::Store.new, mod, linker).call("_start")
  # rescue exit : Awsm::WASI::Exit
  #   exit.code
  # ensure
  #   context.close
  # end
  # ```
  def self.link(linker : Runtime::Linker, context : Context) : Nil
    define(linker, context, MODULE, Snapshot::Preview1)
    define(linker, context, UNSTABLE_MODULE, Snapshot::Unstable)
  end

  private def self.define(linker : Runtime::Linker, context : Context, namespace : String, snapshot : Snapshot) : Nil
    {% begin %}
      {% for group in Calls.ancestors.select(&.name.starts_with?("Awsm::WASI::Preview1::")) %}
        {% for call in group.methods.select { |method| method.visibility == :public } %}
          {% exits = call.return_type.stringify == "NoReturn" %}
          {% name = call.name.stringify %}
          type = Types::FuncType.new(
            Types::ResultType.new([{% for arg in call.args %} {{ arg.restriction.stringify.ends_with?("64") ? "Types::ValueType::I64".id : "Types::ValueType::I32".id }}, {% end %}] of Types::ValueType),
            Types::ResultType.new([{% unless exits %} Types::ValueType::I32 {% end %}] of Types::ValueType))
          {% if name == "sock_accept" %} unless snapshot.unstable? {% else %} begin {% end %}
            linker.define_host_function(namespace, {{name}}, type) do |caller, args|
              memory = caller.memory?("memory") || raise Error::RuntimeError.new("WASI guest exports no memory")
              calls = Calls.new(context, GuestMemory.new(memory), snapshot)
              {% invocation = "calls.#{call.name}(#{call.args.map_with_index { |arg, i| "args[#{i}].as_i#{arg.restriction.stringify.ends_with?("64") ? "64".id : "32".id}.to_#{arg.restriction.stringify.gsub(/UInt/, "u").gsub(/Int/, "i").id}!".id }.splat})".id %}
              {% if exits %}
                {{invocation}}
              {% else %}
                [Runtime::Value.i32(Preview1.errno(context) { {{invocation}} }.value.to_i32)]
              {% end %}
            end
          end
        {% end %}
      {% end %}
    {% end %}
  end

  # :nodoc:
  # Runs one call and reports its outcome as an errno. Ends the guest if its
  # *context* was stopped.
  def self.errno(context : Context, &) : Errno
    outcome = begin
      SystemError.translate { yield }
      Errno::Success
    rescue ex : CallError
      ex.errno
    rescue ex : SystemError
      Errno.from(ex.code)
    rescue ex : Component::LockedDown
      Errno::Canceled
    end
    # Whatever happened, the guest is not to act on it.
    raise Runtime::Interrupted.new if context.ended.ready?
    outcome
  end
end
