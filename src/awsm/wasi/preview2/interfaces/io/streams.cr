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

module Awsm::WASI::Preview2
  module Interfaces
    # I/O interfaces for WASI Preview 2
    module IO
      # Input stream resource for reading bytes
      #
      # Represents a readable stream in the WASI Preview 2 component model.
      # Input streams can be polled for readiness and support both blocking
      # and non-blocking reads.
      #
      # ```
      # stream = InputStream.new(1_u32, STDIN)
      # result = stream.read(1024_u64)
      # if result.ok?
      #   data = result.unwrap
      # end
      # ```
      class InputStream
        getter handle : UInt32
        getter io : ::IO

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

      # Output stream resource for writing bytes
      #
      # Represents a writable stream in the WASI Preview 2 component model.
      # Output streams can be polled for readiness and support both blocking
      # and non-blocking writes with flush control.
      #
      # ```
      # stream = OutputStream.new(2_u32, STDOUT)
      # result = stream.write("Hello!".to_slice)
      # stream.flush
      # ```
      class OutputStream
        getter handle : UInt32
        getter io : ::IO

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
