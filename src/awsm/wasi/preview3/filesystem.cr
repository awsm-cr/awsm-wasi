require "./clocks"

module Awsm::WASI::Preview3
  # :nodoc:
  # `wasi:filesystem`.
  module FilesystemInterfaces
    extend self

    # :nodoc:
    class Codec < Bindings::FilesystemCodec
      def error(ex : SystemError) : Value
        Preview3.case_or_other(NAMES[ex.code]?, ex.message)
      end

      def type(type : FS::FileType) : Value
        Preview3.case_or_other(TYPES[type]?, nil)
      end

      def timestamp(time : Time) : Value?
        ClockInterfaces.instant(time)
      end

      def seconds(timestamp : Component::Values::Record) : Int64
        timestamp["seconds"].as(Int64)
      end
    end

    CODEC = Codec.new

    private TRANSFERS = Transfers.new(Preview3.open_variant(Codec::NAMES.values)) { |ex| CODEC.error(ex) }

    private ENTRY = Types::RecordType.new([
      Types::Field.new("type", Preview3.open_variant(Codec::TYPES.values)),
      Types::Field.new("name", Types::STRING),
    ])

    def define(linker : Component::Linker) : Nil
      Bindings::FilesystemInterfaces.preopens(linker, VERSION, Resources::DESCRIPTOR)
      linker.interface("wasi:filesystem/types@#{VERSION}") do |interface|
        definition = Bindings::Definition.new(interface, ->(ex : SystemError) { CODEC.error(ex).as(Value?) })
        Bindings::FilesystemInterfaces.descriptor(definition, Resources::DESCRIPTOR, CODEC)
        contents(definition)
      end
    end

    private def contents(definition) : Nil
      definition.func("[method]descriptor.read-via-stream") do |call|
        descriptor, offset = Resources::DESCRIPTOR.get(call[0]), call.u64(1)
        TRANSFERS.bytes(call) do
          descriptor.readable_file
          Streams::FileInput.new(descriptor, offset).as(Streams::Input)
        end
      end
      definition.func("[method]descriptor.write-via-stream") do |call|
        descriptor, offset = Resources::DESCRIPTOR.get(call[0]), call.u64(2)
        TRANSFERS.consume(call, call.reader(1)) { output(descriptor, offset) }
      end
      definition.func("[method]descriptor.append-via-stream") do |call|
        descriptor = Resources::DESCRIPTOR.get(call[0])
        TRANSFERS.consume(call, call.reader(1)) { output(descriptor, nil) }
      end
      definition.func("[method]descriptor.read-directory") do |call|
        descriptor = Resources::DESCRIPTOR.get(call[0])
        TRANSFERS.listing(call, ENTRY, -> { call.host.listings.open(descriptor.entries) }) { |entry| CODEC.entry(entry).as(Value) }
      end
    end

    # Fails before anything is taken from the guest.
    private def output(descriptor : FS::Descriptor, offset : UInt64?) : Streams::Output
      descriptor.writable_file
      Streams::FileOutput.new(descriptor, offset)
    end
  end
end
