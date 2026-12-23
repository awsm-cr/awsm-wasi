# WASI Preview 2: wasi:io/streams@0.2.0
#
# Provides input and output stream resources using the WASI Preview 2
# component model. Streams are resources with explicit lifetime management
# and can be used for reading and writing data.
#
# Preview 2 streams differ from Preview 1 in that they:
# - Are explicit resource types with handles
# - Support async/pollable operations
# - Have more structured error handling

# WASI Preview 2 (`wasi:*@0.2.0`) namespace.
module Awsm::WASI::Preview2
  # WASI Preview 2 interface implementations (`wasi:*@0.2.0`).
  module Interfaces
    # I/O interfaces for WASI Preview 2 (`wasi:io/streams@0.2.0`, `wasi:io/poll@0.2.0`).
    #
    # ```
    # out = Awsm::WASI::Preview2::Interfaces::IO::OutputStream.new(1_u32, STDOUT)
    # out.write("hello\n".to_slice)
    # ```
    module IO
      # Input stream resource (`wasi:io/streams@0.2.0#input-stream`).
      #
      # Wraps a Crystal `::IO` object with an explicit WASI resource `handle` and
      # supports non-blocking (`read`) and blocking (`blocking_read`) reads.
      #
      # ```
      # stream = Awsm::WASI::Preview2::Interfaces::IO::InputStream.new(1_u32, IO::Memory.new("hi"))
      # result = stream.read(1024_u64)
      # result.unwrap # => Bytes[104, 105]
      # ```
      class InputStream
        getter handle : UInt32
        getter io : ::IO

        # Creates a new `InputStream` resource.
        #
        # - `handle`: Resource table handle assigned to this stream.
        # - `io`: Underlying readable Crystal `::IO`.
        def initialize(@handle : UInt32, @io : ::IO)
        end

        # Read up to len bytes from the stream
        # Returns the bytes read or an error
        def read(len : UInt64) : WASI::Result(Bytes, WASI::StreamError)
          buffer = Bytes.new(len)
          begin
            bytes_read = @io.read(buffer)
            WASI::Result(Bytes, WASI::StreamError).ok(buffer[0, bytes_read])
          rescue ex : ::IO::Error
            WASI::Result(Bytes, WASI::StreamError).err(WASI::StreamError::LastOperationFailed)
          end
        end

        # Blocking read - reads exactly len bytes or fails
        def blocking_read(len : UInt64) : WASI::Result(Bytes, WASI::StreamError)
          buffer = Bytes.new(len)
          begin
            @io.read_fully(buffer)
            WASI::Result(Bytes, WASI::StreamError).ok(buffer)
          rescue ex : ::IO::EOFError
            WASI::Result(Bytes, WASI::StreamError).err(WASI::StreamError::Closed)
          rescue ex : ::IO::Error
            WASI::Result(Bytes, WASI::StreamError).err(WASI::StreamError::LastOperationFailed)
          end
        end
      end

      # Output stream resource (`wasi:io/streams@0.2.0#output-stream`).
      #
      # Wraps a Crystal `::IO` object with an explicit WASI resource `handle` and
      # supports `write`, `blocking_write`, and `flush`.
      #
      # ```
      # buf = IO::Memory.new
      # stream = Awsm::WASI::Preview2::Interfaces::IO::OutputStream.new(2_u32, buf)
      # stream.write("Hello!".to_slice)
      # stream.flush
      # ```
      class OutputStream
        getter handle : UInt32
        getter io : ::IO

        # Creates a new `OutputStream` resource.
        #
        # - `handle`: Resource table handle assigned to this stream.
        # - `io`: Underlying writable Crystal `::IO`.
        def initialize(@handle : UInt32, @io : ::IO)
        end

        # Write bytes to the stream
        # Returns number of bytes written or an error
        def write(data : Bytes) : WASI::Result(UInt64, WASI::StreamError)
          begin
            @io.write(data)
            WASI::Result(UInt64, WASI::StreamError).ok(data.size.to_u64)
          rescue ex : ::IO::Error
            WASI::Result(UInt64, WASI::StreamError).err(WASI::StreamError::LastOperationFailed)
          end
        end

        # Blocking write - writes all bytes or fails
        def blocking_write(data : Bytes) : WASI::Result(UInt64, WASI::StreamError)
          write(data)
        end

        # Flush any buffered data
        def flush : WASI::Result(Nil, WASI::StreamError)
          begin
            @io.flush
            WASI::Result(Nil, WASI::StreamError).ok(nil)
          rescue ex : ::IO::Error
            WASI::Result(Nil, WASI::StreamError).err(WASI::StreamError::LastOperationFailed)
          end
        end
      end
    end
  end
end
