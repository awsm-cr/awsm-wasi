require "./definition"

module Awsm::WASI::Bindings
  # The parts of `wasi:cli` that only differ in names between versions.
  module CLIInterfaces
    extend self

    # The `terminal-input` and `terminal-output` resources carry no data.
    class Terminal
    end

    def environment(linker : Component::Linker, version : String, cwd_function : String) : Nil
      linker.interface("wasi:cli/environment@#{version}") do |interface|
        definition = Definition.new(interface)
        definition.func("get-environment") do |call|
          V.list(call.host.config.env.map { |name, value| V.tuple(name, value) })
        end
        definition.func("get-arguments") { |call| V.list(call.host.config.args) }
        definition.func(cwd_function) { |call| V.option(call.host.config.cwd) }
      end
    end

    def exit(linker : Component::Linker, version : String) : Nil
      linker.interface("wasi:cli/exit@#{version}") do |interface|
        definition = Definition.new(interface)
        definition.func("exit") { |call| raise Exit.new(call[0].as(Component::Values::Result).ok? ? 0_u32 : 1_u32) }
        definition.func("exit-with-code") { |call| raise Exit.new(call.u8(0).to_u32) }
      end
    end

    def terminals(linker : Component::Linker, version : String, input : ResourceKind(Terminal), output : ResourceKind(Terminal)) : Nil
      linker.interface("wasi:cli/terminal-input@#{version}", &.resource("terminal-input", input.type))
      linker.interface("wasi:cli/terminal-output@#{version}", &.resource("terminal-output", output.type))
      terminal(linker, version, "stdin", "input", input, &.stdin.terminal?)
      terminal(linker, version, "stdout", "output", output, &.stdout.terminal?)
      terminal(linker, version, "stderr", "output", output, &.stderr.terminal?)
    end

    private def terminal(linker, version, name : String, direction : String, kind : ResourceKind(Terminal), &present : Host -> Bool) : Nil
      linker.interface("wasi:cli/terminal-#{name}@#{version}") do |interface|
        definition = Definition.new(interface)
        definition.resource("terminal-#{direction}", kind)
        definition.func("get-terminal-#{name}") do |call|
          V.option(present.call(call.host) ? kind.own(call.host, Terminal.new) : nil)
        end
      end
    end
  end
end
