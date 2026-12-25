require "../streams/view"
require "./resources"

module Awsm::WASI::Preview3
  # :nodoc:
  # The imports of `wasi:cli`.
  module CLIInterfaces
    extend self

    private ERRORS = Types::EnumType.new(["io", "illegal-byte-sequence", "pipe"])

    private TRANSFERS = Transfers.new(ERRORS) do |ex|
      name = case ex.code
             when .illegal_byte_sequence? then "illegal-byte-sequence"
             when .pipe?                  then "pipe"
             else                              "io"
             end
      V.enum(name).as(Value)
    end

    def define(linker : Component::Linker) : Nil
      Bindings::CLIInterfaces.environment(linker, VERSION, "get-initial-cwd")
      Bindings::CLIInterfaces.exit(linker, VERSION)
      Bindings::CLIInterfaces.terminals(linker, VERSION, Resources::TERMINAL_INPUT, Resources::TERMINAL_OUTPUT)
      # Only has a type, but guests may import it all the same.
      linker.interface("wasi:cli/types@#{VERSION}") { }
      linker.interface("wasi:cli/stdin@#{VERSION}") do |interface|
        Bindings::Definition.new(interface).func("read-via-stream") do |call|
          host = call.host
          # Stdin can be read by several streams, one after the other.
          TRANSFERS.bytes(call) { Streams::InputView.new(host.stdin) { }.as(Streams::Input) }
        end
      end
      output(linker, "stdout", &.stdout)
      output(linker, "stderr", &.stderr)
    end

    private def output(linker, name : String, &sink : Host -> Streams::IOOutput) : Nil
      linker.interface("wasi:cli/#{name}@#{VERSION}") do |interface|
        Bindings::Definition.new(interface).func("write-via-stream") do |call|
          host = call.host
          TRANSFERS.consume(call, call.reader(0)) { sink.call(host).as(Streams::Output) }
        end
      end
    end
  end
end
