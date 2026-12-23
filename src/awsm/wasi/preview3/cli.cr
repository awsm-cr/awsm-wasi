# WASI Preview 3 (`wasi:*@0.3.0`) fiber-native async component model implementation.
module Awsm::WASI::Preview3
  # WASI 0.3 CLI interfaces:
  # - `wasi:cli/environment@0.3.0`
  # - `wasi:cli/exit@0.3.0`
  # - `wasi:cli/stdin@0.3.0` (`read-via-stream` -> `stream<u8>`)
  # - `wasi:cli/stdout@0.3.0` (`write-via-stream(stream<u8>)`)
  # - `wasi:cli/stderr@0.3.0` (`write-via-stream(stream<u8>)`)
  #
  # ```
  # env = Awsm::WASI::Preview3::CLI::Environment.new(
  #   args: ["app", "--flag"],
  #   env: {"ENV" => "prod"},
  #   initial_cwd: "/work"
  # )
  # env.get_arguments # => ["app", "--flag"]
  # ```
  module CLI
    # Implementation of `wasi:cli/environment@0.3.0`.
    #
    # Holds command-line arguments, environment variables, and an optional
    # initial working directory for a WASI 0.3 component.
    #
    # ```
    # env = Awsm::WASI::Preview3::CLI::Environment.new(args: ["prog"], env: {"A" => "1"})
    # env.get_environment # => [{"A", "1"}]
    # ```
    class Environment
      getter args : Array(String)
      getter env : Hash(String, String)
      getter initial_cwd : String?

      # Creates a new WASI 0.3 `Environment`.
      #
      # - `args`: Command-line arguments (defaults to empty array).
      # - `env`: Environment variable map (defaults to empty hash).
      # - `initial_cwd`: Optional initial working directory path.
      def initialize(@args : Array(String) = [] of String,
                     @env : Hash(String, String) = {} of String => String,
                     @initial_cwd : String? = nil)
      end

      # Returns all environment variables as an array of `{key, value}` tuples.
      #
      # Maps to `wasi:cli/environment@0.3.0#get-environment`.
      def get_environment : Array({String, String})
        @env.map { |k, v| {k, v} }
      end

      # Returns a duplicate array of the command-line arguments.
      #
      # Maps to `wasi:cli/environment@0.3.0#get-arguments`.
      def get_arguments : Array(String)
        @args.dup
      end

      # Returns the initial working directory path, or `nil` if unset.
      #
      # Maps to `wasi:cli/environment@0.3.0#initial-cwd`.
      def initial_cwd : String?
        @initial_cwd
      end
    end

    # Implementation of `wasi:cli/exit@0.3.0`.
    #
    # Terminates guest execution by raising `Awsm::WASI::ExitException`.
    #
    # ```
    # begin
    #   Awsm::WASI::Preview3::CLI::Exit.exit(true)
    # rescue ex : Awsm::WASI::ExitException
    #   ex.code # => 0
    # end
    # ```
    module Exit
      # Exits with status `0` when `ok` is `true`, or `1` when `false`.
      #
      # Maps to `wasi:cli/exit@0.3.0#exit`.
      #
      # - `ok`: `true` for success (`0`), `false` for failure (`1`).
      def self.exit(ok : Bool) : NoReturn
        raise Awsm::WASI::ExitException.new(ok ? 0 : 1)
      end

      # Exits with the exact 8-bit `status_code`.
      #
      # Maps to `wasi:cli/exit@0.3.0#exit-with-code`.
      #
      # - `status_code`: Unsigned 8-bit exit status code (`0..255`).
      def self.exit_with_code(status_code : UInt8) : NoReturn
        raise Awsm::WASI::ExitException.new(status_code.to_i32)
      end
    end

    # WASI 0.3 stream-based stdio (`wasi:cli/stdin@0.3.0`, `stdout@0.3.0`, `stderr@0.3.0`).
    #
    # Replaces WASI 0.2 `wasi:io/streams` with fiber-native `AsyncStream(UInt8)`
    # and `AsyncFuture` primitives.
    #
    # ```
    # out_buf = IO::Memory.new
    # stdio = Awsm::WASI::Preview3::CLI::Stdio.new(stdout_io: out_buf)
    # stream = Awsm::Component::AsyncRuntime::AsyncStream(UInt8).from_bytes("hi".to_slice)
    # stdio.write_stdout_via_stream(stream)
    # out_buf.to_s # => "hi"
    # ```
    class Stdio
      getter stdin_io : ::IO
      getter stdout_io : ::IO
      getter stderr_io : ::IO

      # Creates a WASI 0.3 `Stdio` wrapper around the given Crystal `::IO` objects.
      #
      # - `stdin_io`: Readable IO for `stdin` (defaults to `STDIN`).
      # - `stdout_io`: Writable IO for `stdout` (defaults to `STDOUT`).
      # - `stderr_io`: Writable IO for `stderr` (defaults to `STDERR`).
      def initialize(@stdin_io : ::IO = STDIN, @stdout_io : ::IO = STDOUT, @stderr_io : ::IO = STDERR)
      end

      # Streams bytes from `stdin_io` into an `AsyncStream(UInt8)` on a background fiber.
      #
      # Maps to `wasi:cli/stdin@0.3.0`:
      # `read-via-stream() -> tuple<stream<u8>, future<result<_, error-code>>>`.
      #
      # Returns `{stream, done}` where `done` resolves with `Result.ok(nil)` on EOF
      # or `Result.err(Errno::Io)` on I/O failure.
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
