require "../spec_helper"
require "awsm-wat"

private IMPORTS = <<-WAT
  (import "wasi" "thread-spawn" (func $spawn (param i32) (result i32)))
  (import "wasi_snapshot_preview1" "proc_exit" (func $exit (param i32)))
  (import "wasi_snapshot_preview1" "poll_oneoff" (func $poll (param i32 i32 i32 i32) (result i32)))
  (import "wasi_snapshot_preview1" "fd_read" (func $read (param i32 i32 i32 i32) (result i32)))
  (import "wasi_snapshot_preview1" "fd_write" (func $write (param i32 i32 i32 i32) (result i32)))
  (import "env" "memory" (memory 1 4 shared))
  (export "memory" (memory 0))
  (func $forever (drop (memory.atomic.wait32 (i32.const 0) (i32.const 0) (i64.const -1))))
  (func $spin (loop $again (br $again)))
  ;; Waits an hour in one call to the host.
  (func $sleep
    (i32.store (i32.const 1040) (i32.const 1))
    (i64.store (i32.const 1048) (i64.const 3600_000_000_000))
    (drop (call $poll (i32.const 1024) (i32.const 1100) (i32.const 1) (i32.const 1200))))
  WAT

private class Program
  getter threads : Awsm::WASI::Preview1::Threads
  getter config = Awsm::WASI::Config.new

  def initialize(body : String, limits = Awsm::Runtime::ExecutionLimits.default, max_threads = 4, parallel = true,
                 @linker = Awsm::Runtime::Linker.new, imports = IMPORTS,
                 memory_budget : Awsm::Runtime::MemoryBudget? = nil, & : Awsm::WASI::Config ->)
    @config.max_threads = max_threads
    @config.thread_context = Fiber::ExecutionContext::Parallel.new("guest", 4) if parallel
    yield @config
    context = Awsm::WASI::Preview1::Context.new(@config)
    Awsm::WASI::Preview1.link(@linker, context)
    mod = Awsm::Runtime::CompiledModule.new(Awsm::Text::Parser.parse("(module #{imports} #{body})"))
    @threads = Awsm::WASI::Preview1::Threads.new(context, mod, @linker, limits, memory_budget)
  end

  def self.new(body : String, **options)
    new(body, **options) { }
  end

  # The results of `run`, after which all threads must have ended.
  def run(name = "run") : Array(Awsm::Value)
    instance = nil.as(Awsm::Runtime::ModuleInstance?)
    threads.run { (instance = threads.instantiate).call(name) }
  ensure
    started = Time.instant
    threads.close
    # `close` gives up after five seconds.
    (Time.instant - started).should be < 4.seconds
    threads.count.should eq 0
  end
end

# Ways to be busy when others end the program.
private BUSY = {
  "waiting in memory"    => "(call $forever)",
  "computing"            => "(call $spin)",
  "sleeping in the host" => "(call $sleep)",
  "reading"              => <<-WAT,
  (i32.store (i32.const 2000) (i32.const 3000))
  (i32.store (i32.const 2004) (i32.const 1))
  (drop (call $read (i32.const 0) (i32.const 2000) (i32.const 1) (i32.const 2008)))
  WAT
}

# Yields something that never has any data.
private def with_silence(& : IO ->) : Nil
  reader, writer = IO.pipe
  begin
    yield reader
  ensure
    writer.close
    reader.close
  end
end

describe Awsm::WASI::Preview1::Threads do
  {true, false}.each do |parallel|
    it "runs threads that share the memory#{" on several system threads" if parallel}" do
      program = Program.new(<<-WAT, parallel: parallel)
        (func (export "wasi_thread_start") (param $number i32) (param $argument i32)
          (drop (i32.atomic.rmw.add (i32.const 100) (local.get $argument)))
          (drop (i32.atomic.rmw.or (i32.const 104) (i32.shl (i32.const 1) (local.get $number))))
          (drop (i32.atomic.rmw.add (i32.const 108) (i32.const 1)))
          (drop (memory.atomic.notify (i32.const 108) (i32.const 1))))
        (func (export "run") (result i32 i32) (local $i i32) (local $seen i32)
          (loop $next
            (if (i32.le_s (call $spawn (i32.shl (i32.const 1) (local.get $i))) (i32.const 0)) (then unreachable))
            (br_if $next (i32.lt_u (local.tee $i (i32.add (local.get $i) (i32.const 1))) (i32.const 4))))
          (loop $wait
            (local.set $seen (i32.atomic.load (i32.const 108)))
            (if (i32.lt_u (local.get $seen) (i32.const 4))
              (then
                (drop (memory.atomic.wait32 (i32.const 108) (local.get $seen) (i64.const -1)))
                (br $wait))))
          (i32.atomic.load (i32.const 100))
          (i32.atomic.load (i32.const 104)))
        WAT
      program.run.map(&.as_i32).should eq [15, 0b11110]
    end
  end

  it "starts no more threads than allowed, and new ones once others ended" do
    program = Program.new(<<-WAT, max_threads: 2)
      (func (export "wasi_thread_start") (param i32 i32)
        (drop (memory.atomic.wait32 (i32.const 0) (i32.const 0) (i64.const -1)))
        (drop (i32.atomic.rmw.add (i32.const 4) (i32.const 1))))
      (func (export "run") (result i32 i32 i32 i32) (local $late i32)
        (call $spawn (i32.const 0))
        (call $spawn (i32.const 0))
        (call $spawn (i32.const 0))
        (i32.atomic.store (i32.const 0) (i32.const 1))
        (loop $wake
          (drop (memory.atomic.notify (i32.const 0) (i32.const -1)))
          (br_if $wake (i32.lt_u (i32.atomic.load (i32.const 4)) (i32.const 2))))
        ;; They still have to return.
        (loop $again
          (br_if $again (i32.lt_s (local.tee $late (call $spawn (i32.const 0))) (i32.const 0))))
        (local.get $late))
      WAT
    program.run.map(&.as_i32).should eq [1, 2, -6, 3]
  end

  BUSY.each do |name, code|
    it "ends all threads when one traps while the first is #{name}" do
      with_silence do |silence|
        program = Program.new(<<-WAT) { |config| config.stdin = silence }
          (func (export "wasi_thread_start") (param i32 i32)
            (drop (memory.atomic.wait32 (i32.const 8) (i32.const 0) (i64.const 20_000_000)))
            unreachable)
          (func (export "run") (drop (call $spawn (i32.const 0))) #{code})
          WAT
        expect_raises(Awsm::Error::Trap, "unreachable") { program.run }
        # The program stays ended.
        expect_raises(Awsm::Error::Trap, "unreachable") { program.run }
      end
    end

    it "ends threads that are #{name} when one exits, or the first returns" do
      with_silence do |silence|
        body = <<-WAT
          (func (export "wasi_thread_start") (param i32) (param $what i32)
            (if (local.get $what)
              (then
                (drop (memory.atomic.wait32 (i32.const 8) (i32.const 0) (i64.const 20_000_000)))
                (call $exit (local.get $what))))
            #{code})
          (func (export "exit")
            (drop (call $spawn (i32.const 0)))
            (drop (call $spawn (i32.const 0)))
            (drop (call $spawn (i32.const 7)))
            (call $forever))
          (func (export "run")
            (drop (call $spawn (i32.const 0)))
            (drop (memory.atomic.wait32 (i32.const 8) (i32.const 0) (i64.const 20_000_000))))
          WAT
        program = Program.new(body) { |config| config.stdin = silence }
        expect_raises(Awsm::WASI::Exit) { program.run("exit") }.code.should eq 7
        Program.new(body) { |config| config.stdin = silence }.run.should be_empty
      end
    end

    it "ends threads that are #{name} when the host interrupts the first" do
      with_silence do |silence|
        program = Program.new(<<-WAT) { |config| config.stdin = silence }
          (func (export "wasi_thread_start") (param i32 i32) #{code})
          (func (export "run") (drop (call $spawn (i32.const 0))) #{code})
          WAT
        instance = program.threads.run { program.threads.instantiate }
        spawn do
          sleep 20.milliseconds
          instance.store.interrupt
        end
        expect_raises(Awsm::Runtime::Interrupted) { program.threads.run { instance.call("run") } }
        program.threads.close
        program.threads.count.should eq 0
      end
    end
  end

  it "counts the instructions of all threads together" do
    body = <<-WAT
      (func (export "wasi_thread_start") (param i32) (param $rounds i32)
        (loop $next (br_if $next (local.tee $rounds (i32.sub (local.get $rounds) (i32.const 1)))))
        (drop (i32.atomic.rmw.add (i32.const 100) (i32.const 1))))
      (func (export "run") (param $threads i32) (local $left i32)
        (local.set $left (local.get $threads))
        (loop $next
          (drop (call $spawn (i32.const 2_000_000)))
          (br_if $next (local.tee $left (i32.sub (local.get $left) (i32.const 1)))))
        (loop $wait (br_if $wait (i32.lt_u (i32.atomic.load (i32.const 100)) (local.get $threads)))))
      WAT
    # Each thread takes about eight million.
    limits = Awsm::Runtime::ExecutionLimits.new(max_instructions: 25_000_000)
    {true, false}.each do |parallel|
      greedy = Program.new(body, limits: limits, parallel: parallel)
      expect_raises(Awsm::Runtime::GasExhausted) do
        greedy.threads.run { greedy.threads.instantiate.call("run", [Awsm::Value.i32(4)]) }
      end
      greedy.threads.close
      greedy.threads.count.should eq 0
    end
    # Without a first thread that burns instructions, one stays below.
    program = Program.new(<<-WAT, limits: limits)
      (func (export "wasi_thread_start") (param i32 i32) (local $rounds i32)
        (local.set $rounds (i32.const 2_000_000))
        (loop $next (br_if $next (local.tee $rounds (i32.sub (local.get $rounds) (i32.const 1)))))
        (drop (i32.atomic.rmw.add (i32.const 100) (i32.const 1))))
      (func (export "run") (result i32) (call $spawn (i32.const 0)))
      (func (export "done") (result i32) (i32.atomic.load (i32.const 100)))
      WAT
    instance = program.threads.run { program.threads.instantiate }
    program.threads.run { instance.call("run") }
    until program.threads.count == 0
      sleep 1.millisecond
    end
    program.threads.run { instance.call("done") }[0].as_i32.should eq 1
    program.threads.close
  end

  it "limits a guest that does nothing but start threads" do
    program = Program.new(<<-WAT, limits: Awsm::Runtime::ExecutionLimits.new(max_instructions: 3_000_000))
      (table 50_000 funcref)
      (func (export "wasi_thread_start") (param i32 i32) (drop (i32.atomic.rmw.add (i32.const 100) (i32.const 1))))
      (func (export "run") (loop $next (drop (call $spawn (i32.const 0))) (br $next)))
      WAT
    expect_raises(Awsm::Runtime::GasExhausted) { program.run }
  end

  it "counts memories and tables of all threads together" do
    body = <<-WAT
      (table 10_000 funcref)
      (func (export "wasi_thread_start") (param i32 i32) (call $forever))
      (func (export "run") (drop (call $spawn (i32.const 0))) (call $forever))
      WAT
    room = Awsm::Runtime::ExecutionLimits.new(max_total_memory: 65_536_u64 + 100_000)
    expect_raises(Awsm::Error::RuntimeError, "exceed the limit") { Program.new(body, limits: room).run }
    none = Awsm::Runtime::ExecutionLimits.new(max_total_memory: 60_000_u64)
    expect_raises(Awsm::Error::RuntimeError, "exceed the limit") { Program.new(body, limits: none) }
  end

  it "keeps what several threads write at once in one piece" do
    output = IO::Memory.new
    program = Program.new(<<-WAT) { |config| config.stdout = config.stderr = output }
      (func (export "wasi_thread_start") (param $number i32) (param i32) (local $at i32) (local $rounds i32)
        (local.set $at (i32.mul (local.get $number) (i32.const 4096)))
        (memory.fill (i32.add (local.get $at) (i32.const 16)) (i32.add (i32.const 64) (local.get $number)) (i32.const 99))
        (i32.store8 offset=115 (local.get $at) (i32.const 10))
        (i32.store (local.get $at) (i32.add (local.get $at) (i32.const 16)))
        (i32.store offset=4 (local.get $at) (i32.const 100))
        (local.set $rounds (i32.const 200))
        (loop $next
          (drop (call $write (i32.add (i32.const 1) (i32.and (local.get $rounds) (i32.const 1)))
            (local.get $at) (i32.const 1) (i32.add (local.get $at) (i32.const 8))))
          (br_if $next (local.tee $rounds (i32.sub (local.get $rounds) (i32.const 1)))))
        (drop (i32.atomic.rmw.add (i32.const 100) (i32.const 1)))
        (drop (memory.atomic.notify (i32.const 100) (i32.const 1))))
      (func (export "run") (local $seen i32)
        (drop (call $spawn (i32.const 0))) (drop (call $spawn (i32.const 0)))
        (drop (call $spawn (i32.const 0))) (drop (call $spawn (i32.const 0)))
        (loop $wait
          (local.set $seen (i32.atomic.load (i32.const 100)))
          (if (i32.lt_u (local.get $seen) (i32.const 4))
            (then
              (drop (memory.atomic.wait32 (i32.const 100) (local.get $seen) (i64.const -1)))
              (br $wait)))))
      WAT
    program.run
    output.to_s.lines.tally.should eq({"A" * 99 => 200, "B" * 99 => 200, "C" * 99 => 200, "D" * 99 => 200})
  end

  it "raises what goes wrong while a thread is made" do
    program = Program.new(<<-WAT)
      (func $start (if (i32.atomic.rmw.add (i32.const 100) (i32.const 1)) (then unreachable)))
      (start $start)
      (func (export "wasi_thread_start") (param i32 i32))
      (func (export "run") (drop (call $spawn (i32.const 0))) (call $forever))
      WAT
    expect_raises(Awsm::Error::Trap, "unreachable") { program.run }
  end

  it "refuses modules that cannot have threads" do
    entry = %[(func (export "wasi_thread_start") (param i32 i32))]
    {"", %[(func (export "wasi_thread_start") (param i32))], %[(global (export "wasi_thread_start") i32 (i32.const 0))]}.each do |body|
      expect_raises(Awsm::Error::ImportError, "exports no wasi_thread_start") { Program.new(body) }
    end

    i32 = Awsm::Types::ValueType::I32
    limits = Awsm::Types::Limits.new(1, 1)
    {
      %[(global (mut i32))]  => Awsm::Runtime::Global.new(Awsm::Types::GlobalType.new(i32, true), Awsm::Value.i32(1)),
      %[(global externref)]  => Awsm::Runtime::Global.new(Awsm::Types::GlobalType.new(Awsm::Types::ValueType::ExternRef, false), Awsm::Value.extern_ref(1)),
      %[(table 1 1 funcref)] => Awsm::Runtime::Table.new(Awsm::Types::TableType.new(limits, Awsm::Types::ValueType::FuncRef)),
      %[(memory 1 1)]        => Awsm::Runtime::Memory.new(limits),
    }.each do |type, extern|
      linker = Awsm::Runtime::Linker.new.define("host", "it", extern)
      expect_raises(Awsm::Error::ImportError, "cannot be shared between threads") do
        Program.new(entry, linker: linker, imports: %[(import "host" "it" #{type})])
      end
    end

    # These can.
    linker = Awsm::Runtime::Linker.new
    linker.define("host", "it", Awsm::Runtime::Global.new(Awsm::Types::GlobalType.new(i32, false), Awsm::Value.i32(5)))
    memory = Awsm::Runtime::Memory.new(Awsm::Types::Limits.new(1, 4), shared: true)
    linker.define("env", "memory", memory)
    program = Program.new(%[#{entry} (func (export "run") (i32.store (i32.const 0) (global.get 0)))],
      linker: linker, imports: %[(import "host" "it" (global i32)) #{IMPORTS}])
    program.run
    memory.read(Int32, 0).should eq 5
  end

  it "counts the memories of all threads for a memory budget" do
    budget = Awsm::Runtime::MemoryBudget.new(2_u64 << 16)
    program = Program.new(%[(func (export "wasi_thread_start") (param i32 i32)) (func (export "run") (result i32) (memory.grow (i32.const 1)) (memory.grow (i32.const 1)) i32.add)],
      memory_budget: budget)
    budget.used.should eq 1_u64 << 16
    # One page more is allowed, a third is not.
    program.run.should eq [Awsm::Value.i32(0)]
    budget.used.should eq 2_u64 << 16
  end

  it "tells whether a module has threads" do
    {
      %[(import "wasi" "thread-spawn" (func (param i32) (result i32)))] => true,
      %[(import "env" "memory" (memory 1 1 shared))]                    => true,
      %[(import "env" "memory" (memory 1 1))]                           => false,
      %[(memory 1 1 shared)]                                            => false,
    }.each do |source, expected|
      mod = Awsm::Runtime::CompiledModule.new(Awsm::Text::Parser.parse("(module #{source})"))
      Awsm::WASI::Preview1::Threads.used_by?(mod).should eq expected
    end
  end
end
