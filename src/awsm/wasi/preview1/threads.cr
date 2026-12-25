require "./linker"

module Awsm::WASI::Preview1
  # A program that can start threads with
  # [wasi-threads](https://github.com/WebAssembly/wasi-threads), as those do that
  # are compiled for `wasm32-wasip1-threads`.
  #
  # Each thread has an instance and a store of its own. What they share is the
  # memory that the module imports, and the *context*. A thread that traps, or
  # calls `proc_exit`, ends all of them, and so does the first one by returning.
  #
  # ```
  # config = Awsm::WASI::Config.new
  # config.max_threads = 8
  # config.thread_context = Fiber::ExecutionContext::Parallel.new("guest", 4)
  # context = Awsm::WASI::Preview1::Context.new(config)
  # linker = Awsm::Runtime::Linker.new
  # Awsm::WASI::Preview1.link(linker, context)
  # threads = Awsm::WASI::Preview1::Threads.new(context, mod, linker)
  # begin
  #   threads.run { threads.instantiate.call("_start") }
  # rescue exit : Awsm::WASI::Exit
  #   exit.code
  # ensure
  #   threads.close
  # end
  # ```
  class Threads
    # Module name of `thread-spawn`.
    MODULE = "wasi"

    # What a new thread calls, with its number and the argument of `thread-spawn`.
    ENTRY = "wasi_thread_start"

    # Numbers of threads are below this, so that others are free for errors.
    private NUMBERS = 1 << 29

    # Longest wait for threads to end, which a function of the host can delay.
    private LINGER = 5.seconds

    # Whether *mod* imports what only programs with threads need.
    def self.used_by?(mod : Runtime::CompiledModule) : Bool
      mod.module.imports.any? do |import|
        descriptor = import.descriptor
        next true if descriptor.is_a?(AST::Import::MemoryImport) && descriptor.mem_type.shared?
        import.module_name == MODULE && import.name == "thread-spawn"
      end
    end

    # Prepares a program made of *mod*, whose imports come from *linker*. Adds
    # `thread-spawn` and the shared memories that *mod* imports to it, if they are
    # not defined yet. The linker must not change afterwards.
    #
    # The instructions that *limits* allow a call are for all threads that it
    # starts, too. All memories and tables count together, and for *memory_budget*,
    # which other programs can share.
    #
    # Raises `Error::ImportError` if *mod* imports something from *linker* that
    # threads cannot share, or if it starts threads but has no `ENTRY`.
    def initialize(@context : Context, @mod : Runtime::CompiledModule, @linker : Runtime::Linker,
                   @limits : Runtime::ExecutionLimits = Runtime::ExecutionLimits.default,
                   memory_budget : Runtime::MemoryBudget? = nil)
      @store = Runtime::Store.new(memory_budget)
      @running = {} of Int32 => Runtime::Store
      @lock = Sync::RWLock.new
      @last_number = 0
      @reason = nil.as(Exception?)
      @finished = Signal.new
      @cost = 0_u64
      @cost = instantiation_cost
      link
    end

    # Makes the instance of the first thread. Do so, and call it, within `#run`.
    def instantiate : Runtime::ModuleInstance
      Runtime::ModuleInstance.new(@store, @mod, @linker, @limits)
    end

    # Runs the block as the first thread, where `Config#thread_context` says, and
    # returns its result. Other threads continue afterwards, until `#close`.
    #
    # If the block raises, or another thread fails or exits, this ends all threads
    # and raises why.
    def run(&block : -> T) : T forall T
      result = Channel(T | Exception).new(1)
      raise_reason
      ended = Channel(Nil).new
      start("awsm-wasi-main", Runtime::Meter.current?) do
        result.send(block.call)
      rescue ex
        result.send(ex)
      end
      start("awsm-wasi-interruption", nil) do
        select
        when ended.receive?
        when @store.interruption.receive?
          # Interrupting the first thread's store is how the host ends the program.
          stop(Runtime::Interrupted.new) unless ended.closed?
        end
      end
      begin
        outcome = wait_for(result)
      ensure
        ended.close
      end
      stop(outcome) if outcome.is_a?(Exception)
      raise_reason
      outcome.as(T)
    end

    # Ends all threads and closes the context. Waits for them, but no longer than
    # a few seconds in case functions of the host do not return.
    def close : Nil
      stop(Runtime::Interrupted.new)
      deadline = DeadlinePollable.new(Time.instant + LINGER)
      Pollable.wait([Idle.new(self), deadline] of Pollable)
    end

    # Threads that run at the moment, not counting the first.
    def count : Int32
      @lock.read { @running.size }
    end

    protected getter finished : Signal

    # Ready when only the first thread is left.
    private class Idle < Pollable
      def initialize(@threads : Threads)
      end

      def ready? : Bool
        @threads.count == 0
      end

      def signal : Signal?
        @threads.finished
      end
    end

    # The outcome of the first thread. Once the program has to end, waits for it
    # as `#close` does for others.
    private def wait_for(result : Channel(T)) forall T
      waiter = Signal.waiter
      @context.ended.signal.subscribe(waiter)
      begin
        until @context.ended.ready?
          select
          when outcome = result.receive
            return outcome
          when waiter.receive
          end
        end
      ensure
        @context.ended.signal.unsubscribe(waiter)
      end
      select
      when outcome = result.receive
        outcome
      when timeout(LINGER)
        Runtime::Interrupted.new
      end
    end

    private def start(name : String, meter : Runtime::Meter?, &block : ->) : Nil
      work = -> { Runtime::Meter.use(meter) { block.call } }
      if context = @context.config.thread_context
        context.spawn(name: name, &work)
      else
        spawn(name: name, &work)
      end
    end

    private def raise_reason : Nil
      @lock.read { @reason }.try { |reason| raise reason }
    end

    # Ends all threads. The first *reason* is what `#run` raises.
    private def stop(reason : Exception) : Nil
      stores = @lock.write do
        next if @reason
        @reason = reason
        @running.values << @store
      end
      return unless stores
      stores.each(&.interrupt)
      @context.stop
    end

    # Starts a thread and returns its number, or a negative number if there are
    # too many.
    private def spawn_thread(argument : Int32) : Int32
      Runtime::Meter.current?.try(&.pay(@cost))
      store = @store.sibling
      number = @lock.write do
        next nil if @reason || @running.size >= @context.config.max_threads
        loop do
          @last_number = @last_number % (NUMBERS - 1) + 1
          break unless @running.has_key?(@last_number)
        end
        @running[@last_number] = store
        @last_number
      end
      return -Errno::Again.value.to_i32 unless number
      begin
        start("awsm-wasi-thread", Runtime::Meter.current?) do
          instance = Runtime::ModuleInstance.new(store, @mod, @linker, @limits)
          instance.call(ENTRY, [Value.i32(number), Value.i32(argument)])
        rescue ex
          stop(ex)
        ensure
          forget(number)
        end
      rescue
        # The host has no memory for another stack, for example.
        forget(number)
        return -Errno::Again.value.to_i32
      end
      number
    end

    # Removes a thread that has ended, or never began.
    private def forget(number : Int32) : Nil
      @lock.write { @running.delete(number) }
      @finished.notify
    end

    # Instructions that making another instance costs.
    private def instantiation_cost : UInt64
      mod = @mod.module
      items = mod.functions.size.to_u64 + mod.types.size + mod.imports.size + mod.exports.size + mod.globals.size
      references = mod.elements.sum(0_u64, &.init.size.to_u64) + mod.tables.sum(0_u64) do |table|
        Math.min(table.table_type.limits.min, @limits.max_table_elements)
      end
      bytes = mod.data.sum(0_u64, &.init.size.to_u64)
      items + references + bytes // Runtime::Activation::WorkUnit::Bytes.value
    end

    private def link : Nil
      type = Types::FuncType.new([Types::ValueType::I32], [Types::ValueType::I32])
      @linker.define_host_function(MODULE, "thread-spawn", type) do |_, args|
        [Value.i32(spawn_thread(args[0].as_i32))]
      end
      @mod.module.imports.each { |import| check(import) }
    end

    private def check(import : AST::Import) : Nil
      descriptor = import.descriptor
      if descriptor.is_a?(AST::Import::MemoryImport) && descriptor.mem_type.shared? && !@linker.defined?(import)
        claim = Runtime::Space::Claim.new(@store.space, @limits.max_total_memory)
        memory = Runtime::Memory.new(descriptor.mem_type.limits, @limits.max_memory_pages, claim, true)
        @linker.define(import.module_name, import.name, memory)
      elsif import.module_name == MODULE && import.name == "thread-spawn"
        fail(import, "the module exports no #{ENTRY}") unless entry?
      elsif extern = @linker.extern?(import)
        fail(import, "cannot be shared between threads") unless shareable?(extern)
      end
    end

    private def fail(import : AST::Import, reason : String) : NoReturn
      raise Error::ImportError.new(import.module_name, import.name, reason)
    end

    # Whether instances of several stores can use *extern* at the same time.
    private def shareable?(extern : Runtime::Extern) : Bool
      case extern
      in Runtime::Memory                                 then extern.shared?
      in Runtime::Global                                 then !extern.type.mutable && extern.type.value_type.ref_type.nil?
      in Runtime::Function, Runtime::Table, Runtime::Tag then false
      end
    end

    private def entry? : Bool
      export = @mod.module.exports.find { |candidate| candidate.name == ENTRY && candidate.kind.function? }
      return false unless export
      type = @mod.info.func_type(@mod.info.functions[export.index])
      type.params.types == [Types::ValueType::I32, Types::ValueType::I32] && type.results.types.empty?
    end
  end
end
