require "./resources"

module Awsm::WASI::Preview2
  # `wasi:filesystem`.
  # :nodoc:
  module FilesystemInterfaces
    extend self

    # :nodoc:
    class Codec < Bindings::FilesystemCodec
      def error(ex : SystemError) : Value
        V.enum(name(ex.code))
      end

      def name(code : ErrorCode) : String
        code.again? ? "would-block" : NAMES.fetch(code, "io")
      end

      def type(type : FS::FileType) : Value
        V.enum(TYPES.fetch(type, "unknown"))
      end

      def timestamp(time : Time) : Value?
        return nil if time.to_unix < 0
        V.record({"seconds" => time.to_unix.to_u64, "nanoseconds" => time.nanosecond.to_u32} of String => Value)
      end

      def seconds(timestamp : Component::Values::Record) : Int64
        seconds = timestamp["seconds"].as(UInt64)
        raise SystemError.new(ErrorCode::Overflow) if seconds > Int64::MAX
        seconds.to_i64
      end
    end

    CODEC = Codec.new

    def define(linker : Component::Linker) : Nil
      Bindings::FilesystemInterfaces.preopens(linker, VERSION, Resources::DESCRIPTOR)
      linker.interface("wasi:filesystem/types@#{VERSION}") do |interface|
        definition = Bindings::Definition.new(interface, ->(ex : SystemError) { CODEC.error(ex).as(Value?) })
        definition.resource("error", Resources::ERROR)
        definition.resource("input-stream", Resources::INPUT_STREAM)
        definition.resource("output-stream", Resources::OUTPUT_STREAM)
        Bindings::FilesystemInterfaces.descriptor(definition, Resources::DESCRIPTOR, CODEC)
        contents(definition)
        listing(definition)
        definition.func("filesystem-error-code") do |call|
          V.option(Resources::ERROR.get(call[0]).as?(SystemError).try { |ex| CODEC.error(ex) })
        end
      end
    end

    private def contents(definition) : Nil
      definition.fallible("[method]descriptor.read-via-stream") do |call|
        Preview2.input_stream(call.host, Streams::FileInput.new(Resources::DESCRIPTOR.get(call[0]), call.u64(1)))
      end
      definition.fallible("[method]descriptor.write-via-stream") do |call|
        Preview2.output_stream(call.host, Streams::FileOutput.new(Resources::DESCRIPTOR.get(call[0]), call.u64(1)))
      end
      definition.fallible("[method]descriptor.append-via-stream") do |call|
        Preview2.output_stream(call.host, Streams::FileOutput.new(Resources::DESCRIPTOR.get(call[0]), nil))
      end
      definition.fallible("[method]descriptor.read") { |call| V.tuple(*Resources::DESCRIPTOR.get(call[0]).read(call.u64(1), call.u64(2))) }
      definition.fallible("[method]descriptor.write") do |call|
        Resources::DESCRIPTOR.get(call[0]).write(call.bytes(1), call.u64(2))
        call.bytes(1).size.to_u64
      end
    end

    private def listing(definition) : Nil
      definition.resource("directory-entry-stream", Resources::DIRECTORY_STREAM)
      definition.fallible("[method]descriptor.read-directory") do |call|
        Resources::DIRECTORY_STREAM.own(call.host, Resources::DESCRIPTOR.get(call[0]).entries.each.as(Iterator(FS::Entry)))
      end
      definition.fallible("[method]directory-entry-stream.read-directory-entry") do |call|
        entry = Resources::DIRECTORY_STREAM.get(call[0]).next
        entry.is_a?(FS::Entry) ? V.some(CODEC.entry(entry)) : V.none
      end
    end
  end
end
