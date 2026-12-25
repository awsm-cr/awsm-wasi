require "./resources"

module Awsm::WASI::Preview2
  # :nodoc:
  # `wasi:io`.
  module IOInterfaces
    extend self

    def define(linker : Component::Linker) : Nil
      linker.interface("wasi:io/poll@#{VERSION}") { |interface| poll(Bindings::Definition.new(interface)) }
      linker.interface("wasi:io/error@#{VERSION}") do |interface|
        definition = Bindings::Definition.new(interface)
        definition.resource("error", Resources::ERROR)
        definition.func("[method]error.to-debug-string") { |call| Resources::ERROR.get(call[0]).message.to_s }
      end
      linker.interface("wasi:io/streams@#{VERSION}") do |interface|
        definition = Bindings::Definition.new(interface)
        definition.resource("error", Resources::ERROR)
        definition.resource("pollable", Resources::POLLABLE)
        definition.resource("input-stream", Resources::INPUT_STREAM)
        definition.resource("output-stream", Resources::OUTPUT_STREAM)
        input(definition)
        output(definition)
      end
    end

    private def poll(definition) : Nil
      definition.resource("pollable", Resources::POLLABLE)
      definition.func("[method]pollable.ready") { |call| Resources::POLLABLE.get(call[0]).pollable.ready? }
      definition.func("[method]pollable.block") { |call| Resources::POLLABLE.get(call[0]).pollable.block(call.host.stopped) }
      definition.func("poll") do |call|
        pollables = call.list(0).map { |handle| Resources::POLLABLE.get(handle).pollable }
        raise Error::Trap.new("cannot poll an empty list") if pollables.empty?
        V.list(Pollable.wait(pollables, call.host.stopped).map(&.to_u32!))
      end
    end

    private def input(definition) : Nil
      streaming(definition, "[method]input-stream.read") { |call| input(call).read(call.u64(1)) }
      streaming(definition, "[method]input-stream.blocking-read") { |call| input(call).blocking_read(call.u64(1), call.host.stopped) }
      streaming(definition, "[method]input-stream.skip") { |call| input(call).read(call.u64(1)).try(&.size.to_u64) }
      streaming(definition, "[method]input-stream.blocking-skip") { |call| input(call).blocking_read(call.u64(1), call.host.stopped).try(&.size.to_u64) }
      definition.func("[method]input-stream.subscribe") do |call|
        Preview2.subscribe(call.host, input(call).source, Resources::INPUT_STREAM.handle(call[0]))
      end
    end

    private def output(definition) : Nil
      streaming(definition, "[method]output-stream.check-write") { |call| output(call).check_write }
      streaming(definition, "[method]output-stream.splice") { |call| splice(call, wait: false) }
      streaming(definition, "[method]output-stream.blocking-splice") { |call| splice(call, wait: true) }
      acting(definition, "[method]output-stream.write") { |call| output(call).write(call.bytes(1)) }
      acting(definition, "[method]output-stream.blocking-write-and-flush") { |call| output(call).blocking_write_and_flush(call.bytes(1), call.host.stopped) }
      acting(definition, "[method]output-stream.flush") { |call| output(call).flush }
      acting(definition, "[method]output-stream.blocking-flush") { |call| output(call).blocking_flush(call.host.stopped) }
      acting(definition, "[method]output-stream.write-zeroes") do |call|
        output(call).write(Bytes.new(Math.min(call.u64(1), Streams::CHUNK + 1)))
      end
      acting(definition, "[method]output-stream.blocking-write-zeroes-and-flush") do |call|
        output(call).blocking_write_and_flush(Bytes.new(Math.min(call.u64(1), OutputStream::MAX_BLOCKING_WRITE + 1)), call.host.stopped)
      end
      definition.func("[method]output-stream.subscribe") do |call|
        Preview2.subscribe(call.host, output(call).sink, Resources::OUTPUT_STREAM.handle(call[0]))
      end
    end

    private def input(call : Bindings::Call) : InputStream
      Resources::INPUT_STREAM.get(call[0])
    end

    private def output(call : Bindings::Call) : OutputStream
      Resources::OUTPUT_STREAM.get(call[0])
    end

    private def splice(call : Bindings::Call, wait : Bool) : UInt64?
      output(call).splice(Resources::INPUT_STREAM.get(call[1]), call.u64(2), wait, call.host.stopped)
    end

    # A function whose block returns nil once the stream is closed.
    private def streaming(definition, name : String, &body : Bindings::Body) : Nil
      definition.func(name) do |call|
        outcome(call) do
          value = body.call(call)
          value.nil? ? closed : V.ok(value)
        end
      end
    end

    # A function whose block returns false once the stream is closed.
    private def acting(definition, name : String, &body : Bindings::Call -> Bool) : Nil
      definition.func(name) do |call|
        outcome(call) { body.call(call) ? V.ok : closed }
      end
    end

    private def outcome(call : Bindings::Call, & : -> Value) : Value
      yield
    rescue ex : SystemError
      V.error(V.variant("last-operation-failed", Resources::ERROR.own(call.host, (ex.cause.as?(Error::Base) || ex).as(Exception))))
    end

    private def closed : Value
      V.error(V.variant("closed"))
    end
  end
end
