require "./resources"

module Awsm::WASI::Preview2
  # :nodoc:
  # The imports of `wasi:cli`.
  module CLIInterfaces
    extend self

    def define(linker : Component::Linker) : Nil
      Bindings::CLIInterfaces.environment(linker, VERSION, "initial-cwd")
      Bindings::CLIInterfaces.exit(linker, VERSION)
      Bindings::CLIInterfaces.terminals(linker, VERSION, Resources::TERMINAL_INPUT, Resources::TERMINAL_OUTPUT)
      linker.interface("wasi:cli/stdin@#{VERSION}") do |interface|
        definition = Bindings::Definition.new(interface)
        definition.resource("input-stream", Resources::INPUT_STREAM)
        # Other handles to stdin stay usable when one is dropped.
        definition.func("get-stdin") { |call| Resources::INPUT_STREAM.own(call.host, InputStream.new(call.host.stdin) { }) }
      end
      output(linker, "stdout", &.stdout)
      output(linker, "stderr", &.stderr)
    end

    private def output(linker, name : String, &sink : Host -> Streams::IOOutput) : Nil
      linker.interface("wasi:cli/#{name}@#{VERSION}") do |interface|
        definition = Bindings::Definition.new(interface)
        definition.resource("output-stream", Resources::OUTPUT_STREAM)
        definition.func("get-#{name}") { |call| Preview2.output_stream(call.host, sink.call(call.host)) }
      end
    end
  end
end
