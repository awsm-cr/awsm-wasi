require "../spec_helper"

# Cannot start the threads of guests.
private class FullContext < Fiber::ExecutionContext::Parallel
  def spawn(*, name : String? = nil, &block : ->) : Fiber
    raise RuntimeError.new("Cannot allocate new fiber stack") if name == "awsm-wasi-thread"
    super(name: name, &block)
  end
end

describe Awsm::WASI::Preview1::Threads do
  it "tells the guest if the host cannot start a thread, and forgets it" do
    mod = Awsm::Runtime::CompiledModule.new(Awsm::Text::Parser.parse(<<-WAT))
      (module
        (import "wasi" "thread-spawn" (func $spawn (param i32) (result i32)))
        (import "env" "memory" (memory 1 1 shared))
        (func (export "wasi_thread_start") (param i32 i32))
        (func (export "start") (result i32) (call $spawn (i32.const 0))))
      WAT
    config = Awsm::WASI::Config.new
    config.max_threads = 1
    config.thread_context = FullContext.new("full", 1)
    context = Awsm::WASI::Preview1::Context.new(config)
    linker = Awsm::Runtime::Linker.new
    Awsm::WASI::Preview1.link(linker, context)
    threads = Awsm::WASI::Preview1::Threads.new(context, mod, linker)
    begin
      threads.run { threads.instantiate.call("start") }[0].as_i32.should be < 0
      threads.count.should eq 0
    ensure
      threads.close
    end
  end
end
