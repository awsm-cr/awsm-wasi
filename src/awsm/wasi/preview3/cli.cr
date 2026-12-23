module Awsm::WASI::Preview3
  # WASI 0.3 CLI interfaces:
  # - `wasi:cli/environment@0.3.0`
  # - `wasi:cli/exit@0.3.0`
  # - `wasi:cli/stdin@0.3.0` (`read-via-stream` -> `stream<u8>`)
  # - `wasi:cli/stdout@0.3.0` (`write-via-stream(stream<u8>)`)
  # - `wasi:cli/stderr@0.3.0` (`write-via-stream(stream<u8>)`)
  module CLI
    class Environment
      getter args : Array(String)
      getter env : Hash(String, String)
      getter initial_cwd : String?

      def initialize(@args : Array(String) = [] of String,
                     @env : Hash(String, String) = {} of String => String,
                     @initial_cwd : String? = nil)
      end

      def get_environment : Array({String, String})
        @env.map { |k, v| {k, v} }
      end

      def get_arguments : Array(String)
        @args.dup
      end

      def initial_cwd : String?
        @initial_cwd
      end
    end

    module Exit
      def self.exit(ok : Bool) : NoReturn
        raise Awsm::WASI::ExitException.new(ok ? 0 : 1)
      end

      def self.exit_with_code(status_code : UInt8) : NoReturn
        raise Awsm::WASI::ExitException.new(status_code.to_i32)
      end
    end

    # WASI 0.3 stream-based stdio (replaces WASI 0.2 wasi:io/streams!)
    class Stdio
      getter stdin_io : ::IO
      getter stdout_io : ::IO
      getter stderr_io : ::IO

      def initialize(@stdin_io : ::IO = STDIN, @stdout_io : ::IO = STDOUT, @stderr_io : ::IO = STDERR)
      end

      # `wasi:cli/stdin@0.3.0`: `read-via-stream() -> tuple<stream<u8>, future<result<_, error-code>>>`
      def read_stdin_via_stream : {Component::AsyncRuntime::AsyncStream(UInt8), Component::AsyncRuntime::AsyncFuture(Awsm::WASI::Result(Nil, Awsm::WASI::Errno))}
        stream = Component::AsyncRuntime::AsyncStream(UInt8).new(1024)
        done = Component::AsyncRuntime::AsyncFuture(Awsm::WASI::Result(Nil, Awsm::WASI::Errno)).new

        spawn do
          begin
            buf = Bytes.new(4096)
            loop do
              n = @stdin_io.read(buf)
              break if n == 0
              n.times { |i| break unless stream.write(buf[i]) }
            end
            stream.close_writable
            done.resolve(Awsm::WASI::Result(Nil, Awsm::WASI::Errno).ok(nil))
          rescue
            stream.close_writable
            done.resolve(Awsm::WASI::Result(Nil, Awsm::WASI::Errno).err(Awsm::WASI::Errno::Io))
          end
        end

        {stream, done}
      end

      # `wasi:cli/stdout@0.3.0`: `async func write-via-stream(data: stream<u8>) -> result<_, error-code>`
      def write_stdout_via_stream(stream : Component::AsyncRuntime::AsyncStream(UInt8)) : Awsm::WASI::Result(Nil, Awsm::WASI::Errno)
        write_to_io(@stdout_io, stream)
      end

      # `wasi:cli/stderr@0.3.0`: `async func write-via-stream(data: stream<u8>) -> result<_, error-code>`
      def write_stderr_via_stream(stream : Component::AsyncRuntime::AsyncStream(UInt8)) : Awsm::WASI::Result(Nil, Awsm::WASI::Errno)
        write_to_io(@stderr_io, stream)
      end

      private def write_to_io(io : ::IO, stream : Component::AsyncRuntime::AsyncStream(UInt8)) : Awsm::WASI::Result(Nil, Awsm::WASI::Errno)
        loop do
          chunk = stream.read_batch(4096)
          break if chunk.empty?
          bytes = Bytes.new(chunk.size) { |i| chunk[i] }
          io.write(bytes)
        end
        io.flush
        Awsm::WASI::Result(Nil, Awsm::WASI::Errno).ok(nil)
      rescue
        Awsm::WASI::Result(Nil, Awsm::WASI::Errno).err(Awsm::WASI::Errno::Io)
      end
    end
  end
end
