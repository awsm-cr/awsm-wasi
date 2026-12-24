require "./poll"
require "../system_error"

module Awsm::WASI
  module Streams
    # Most bytes moved at once, whatever a guest asks for.
    CHUNK = 65_536

    # A source of bytes that never blocks. Ready when data, the end or a failure
    # can be reported.
    abstract class Input < Pollable
      # Reads what is there. Returns 0 at the end of the stream and nil when the
      # caller has to wait. Raises when the stream failed.
      abstract def try_read(slice : Bytes) : Int32?

      abstract def close : Nil

      # Waits for at least one byte. Returns 0 at the end of the stream.
      def read(slice : Bytes) : Int32
        loop do
          if count = try_read(slice)
            return count
          end
          block
        end
      end
    end

    # Reads a file from an offset on.
    class FileInput < Input
      def initialize(@descriptor : FS::Descriptor, @offset : UInt64)
        @descriptor.readable_file
        @descriptor.retain
      end

      def ready? : Bool
        true
      end

      def try_read(slice : Bytes) : Int32?
        @descriptor.read(slice, @offset).tap { |count| @offset += count }
      end

      def close : Nil
        @descriptor.close
      end
    end
  end
end
