require "./types"
require "../common/io"
require "../common/resource_table"

# WASI Preview 1 (`wasi_snapshot_preview1`) namespace.
#
# ```
# cli = Awsm::WASI::Preview1::CLI::Component.default
# ```
module Awsm::WASI::Preview1
  # WASI Preview 1 CLI support (`args_get`, `environ_get`, `proc_exit`, stdio).
  #
  # Provides command-line arguments, environment variables, standard I/O streams,
  # and configurable process exit handling for embedded WebAssembly modules.
  #
  # ```
  # cli = Awsm::WASI::Preview1::CLI::Component.build
  #   .args(["prog", "--help"])
  #   .env({"MODE" => "test"})
  #   .inherit_stdio
  #   .build
  # ```
  module CLI
    # Exception raised when a WASI guest calls `proc_exit` (or WASI 0.2/0.3 `exit`).
    #
    # Carries the integer exit status `code` so host applications can catch and
    # handle guest termination without terminating the host process.
    #
    # ```
    # begin
    #   raise Awsm::WASI::Preview1::CLI::ExitException.new(0)
    # rescue ex : Awsm::WASI::Preview1::CLI::ExitException
    #   ex.code # => 0
    # end
    # ```
    class ExitException < Exception
      getter code : Int32

      # Creates a new `ExitException` with the given exit `code`.
      #
      # - `code`: Process exit status code (0 indicates success).
      def initialize(@code : Int32)
        super("WASI exit: #{@code}")
      end
    end

    # Abstract base class for WASI process exit handlers.
    #
    # Subclasses decide how `proc_exit` behaves when invoked by a guest module
    # (for example, raising `ExitException`, exiting the host process, or invoking
    # a custom callback).
    #
    # ```
    # handler : Awsm::WASI::Preview1::CLI::ExitHandler = Awsm::WASI::Preview1::CLI::ExceptionExitHandler.new
    # ```
    abstract class ExitHandler
      # Handles a guest exit request with the specified `code`.
      #
      # - `code`: Exit status code passed by the guest.
      # Returns `NoReturn` (must raise or terminate execution).
      abstract def exit(code : Int32) : NoReturn
    end

    # Default exit handler that raises `ExitException` for safe host embedding.
    #
    # ```
    # handler = Awsm::WASI::Preview1::CLI::ExceptionExitHandler.new
    # ```
    class ExceptionExitHandler < ExitHandler
      # Raises `ExitException` with the provided `code`.
      #
      # - `code`: Exit status code passed by the guest.
      def exit(code : Int32) : NoReturn
        raise ExitException.new(code)
      end
    end

    # Exit handler that terminates the host OS process directly via `::exit`.
    #
    # ```
    # handler = Awsm::WASI::Preview1::CLI::ProcessExitHandler.new
    # ```
    class ProcessExitHandler < ExitHandler
      # Terminates the current host process with `code`.
      #
      # - `code`: Exit status code passed to the operating system.
      def exit(code : Int32) : NoReturn
        ::exit(code)
      end
    end

    # Exit handler that delegates exit handling to a user-provided callback block.
    #
    # ```
    # handler = Awsm::WASI::Preview1::CLI::CallbackExitHandler.new do |code|
    #   raise "Guest exited with #{code}"
    # end
    # ```
    class CallbackExitHandler < ExitHandler
      # Creates a callback-backed exit handler.
      #
      # - `&callback`: Block invoked with the guest's exit `code`; must not return.
      def initialize(&@callback : Int32 -> NoReturn)
      end

      # Invokes the registered callback with `code`.
      #
      # - `code`: Exit status code passed by the guest.
      def exit(code : Int32) : NoReturn
        @callback.call(code)
      end
    end

    # Holds command-line arguments and environment variables for a Preview 1 guest.
    #
    # Maps to `wasi_snapshot_preview1` `args_get`/`args_sizes_get` and
    # `environ_get`/`environ_sizes_get`.
    #
    # ```
    # env = Awsm::WASI::Preview1::CLI::Environment.new(
    #   args: ["app", "arg1"],
    #   env: {"KEY" => "VALUE"}
    # )
    # env.get_var("KEY") # => "VALUE"
    # ```
    class Environment
      @env : Hash(String, String)
      @args : Array(String)

      # Creates a new `Environment` with optional arguments and environment variables.
      #
      # - `args`: Command-line arguments (defaults to `ARGV`).
      # - `env`: Environment variable map (defaults to `ENV.to_h`).
      def initialize(args : Array(String)? = nil, env : Hash(String, String)? = nil)
        @args = args || ARGV
        @env = env || ENV.to_h
      end

      # Returns all environment variables formatted as `"KEY=VALUE"` strings.
      def get_environment : Array(String)
        @env.map { |k, v| "#{k}=#{v}" }
      end

      # Returns the value of environment variable `name`, or `nil` if unset.
      #
      # - `name`: Environment variable name to look up.
      def get_var(name : String) : String?
        @env[name]?
      end

      # Returns the list of command-line arguments.
      def get_arguments : Array(String)
        @args
      end
    end

    # Manages standard input, output, and error streams and their resource handles.
    #
    # Wraps Crystal `::IO` objects in `Awsm::WASI::IO` stream resources backed by
    # `ResourceTable` instances.
    #
    # ```
    # streams = Awsm::WASI::Preview1::CLI::StandardStreams.new(
    #   stdin_io: IO::Memory.new("in"),
    #   stdout_io: IO::Memory.new,
    #   stderr_io: IO::Memory.new
    # )
    # streams.get_stdout.write("hello".to_slice)
    # ```
    class StandardStreams
      getter stdin : ResourceTable(IO::InputStream)
      getter stdout : ResourceTable(IO::OutputStream)
      getter stderr : ResourceTable(IO::OutputStream)

      @stdin_handle : UInt32
      @stdout_handle : UInt32
      @stderr_handle : UInt32
      @stdin_io : ::IO
      @stdout_io : ::IO
      @stderr_io : ::IO

      # Creates standard streams wrapping the provided `::IO` objects.
      #
      # - `stdin_io`: Readable IO for standard input (defaults to `STDIN`).
      # - `stdout_io`: Writable IO for standard output (defaults to `STDOUT`).
      # - `stderr_io`: Writable IO for standard error (defaults to `STDERR`).
      def initialize(
        stdin_io : ::IO = STDIN,
        stdout_io : ::IO = STDOUT,
        stderr_io : ::IO = STDERR,
      )
        @stdin_io = stdin_io
        @stdout_io = stdout_io
        @stderr_io = stderr_io

        @stdin = ResourceTable(IO::InputStream).new
        @stdout = ResourceTable(IO::OutputStream).new
        @stderr = ResourceTable(IO::OutputStream).new

        # Register standard streams
        @stdin_handle = @stdin.add(IO::InputStream.new(@stdin_io))
        @stdout_handle = @stdout.add(IO::OutputStream.new(@stdout_io))
        @stderr_handle = @stderr.add(IO::OutputStream.new(@stderr_io))
      end

      # Returns the resource handle registered for standard input.
      def stdin_handle : UInt32
        @stdin_handle
      end

      # Returns the resource handle registered for standard output.
      def stdout_handle : UInt32
        @stdout_handle
      end

      # Returns the resource handle registered for standard error.
      def stderr_handle : UInt32
        @stderr_handle
      end

      # Returns the underlying `::IO` object backing standard input.
      def stdin_io : ::IO
        @stdin_io
      end

      # Returns the underlying `::IO` object backing standard output.
      def stdout_io : ::IO
        @stdout_io
      end

      # Returns the underlying `::IO` object backing standard error.
      def stderr_io : ::IO
        @stderr_io
      end

      # Returns the `IO::InputStream` resource for standard input.
      def get_stdin : IO::InputStream
        @stdin.get!(@stdin_handle)
      end

      # Returns the `IO::OutputStream` resource for standard output.
      def get_stdout : IO::OutputStream
        @stdout.get!(@stdout_handle)
      end

      # Returns the `IO::OutputStream` resource for standard error.
      def get_stderr : IO::OutputStream
        @stderr.get!(@stderr_handle)
      end
    end

    # Encapsulates all CLI configuration (stdio, arguments, environment, exit handler)
    # for a Preview 1 `Context`.
    #
    # ```
    # cli = Awsm::WASI::Preview1::CLI::Component.build
    #   .args(["app"])
    #   .inherit_stdio
    #   .build
    # cli.write_stdout("hi\n".to_slice)
    # ```
    class Component
      getter stdin : ::IO
      getter stdout : ::IO
      getter stderr : ::IO
      getter args : Array(String)
      getter env : Hash(String, String)
      getter exit_handler : ExitHandler

      protected def initialize(
        @stdin : ::IO,
        @stdout : ::IO,
        @stderr : ::IO,
        @args : Array(String),
        @env : Hash(String, String),
        @exit_handler : ExitHandler,
      )
      end

      # Returns a new `Builder` for configuring a `Component`.
      #
      # ```
      # cli = Awsm::WASI::Preview1::CLI::Component.build.inherit_stdio.build
      # ```
      def self.build : Builder
        Builder.new
      end

      # Returns a default `Component` inheriting host `STDIN`, `STDOUT`, and `STDERR`.
      #
      # ```
      # cli = Awsm::WASI::Preview1::CLI::Component.default
      # ```
      def self.default : Component
        Builder.new.inherit_stdio.build
      end

      # Writes `data` to `stdout`, flushes it, and returns the number of bytes written.
      #
      # - `data`: Bytes to write to standard output.
      def write_stdout(data : Bytes) : Int32
        stdout.write(data)
        stdout.flush
        data.size.to_i
      end

      # Writes `data` to `stderr`, flushes it, and returns the number of bytes written.
      #
      # - `data`: Bytes to write to standard error.
      def write_stderr(data : Bytes) : Int32
        stderr.write(data)
        stderr.flush
        data.size.to_i
      end

      # Reads up to `max_bytes` from `stdin` and returns the slice of bytes read.
      #
      # - `max_bytes`: Maximum number of bytes to read.
      def read_stdin(max_bytes : Int32) : Bytes
        buffer = Bytes.new(max_bytes)
        bytes_read = stdin.read(buffer)
        buffer[0, bytes_read]
      end

      # Fluent builder for constructing a `CLI::Component`.
      #
      # ```
      # cli = Awsm::WASI::Preview1::CLI::Component::Builder.new
      #   .args(["my-wasm"])
      #   .env({"DEBUG" => "1"})
      #   .inherit_stdio
      #   .build
      # ```
      class Builder
        @stdin : ::IO?
        @stdout : ::IO?
        @stderr : ::IO?
        @args : Array(String)
        @env : Hash(String, String)
        @inherit_env : Bool
        @exit_handler : ExitHandler?

        # Creates a new builder with empty arguments, empty environment, and default streams.
        def initialize
          @stdin = nil
          @stdout = nil
          @stderr = nil
          @args = [] of String
          @env = {} of String => String
          @inherit_env = false
          @exit_handler = nil
        end

        # Sets the standard input stream to `io` and returns `self`.
        #
        # - `io`: Readable `::IO` to use for `stdin`.
        def stdin(io : ::IO) : self
          @stdin = io
          self
        end

        # Sets the standard output stream to `io` and returns `self`.
        #
        # - `io`: Writable `::IO` to use for `stdout`.
        def stdout(io : ::IO) : self
          @stdout = io
          self
        end

        # Sets the standard error stream to `io` and returns `self`.
        #
        # - `io`: Writable `::IO` to use for `stderr`.
        def stderr(io : ::IO) : self
          @stderr = io
          self
        end

        # Configures the component to inherit host `STDIN`, `STDOUT`, and `STDERR`.
        #
        # Returns `self`.
        def inherit_stdio : self
          @stdin = STDIN
          @stdout = STDOUT
          @stderr = STDERR
          self
        end

        # Sets the command-line arguments to `args` and returns `self`.
        #
        # - `args`: Array of argument strings (conventionally starting with program name).
        def args(args : Array(String)) : self
          @args = args
          self
        end

        # Sets the environment variables to `env` and returns `self`.
        #
        # - `env`: Hash mapping environment variable names to values.
        def env(env : Hash(String, String)) : self
          @env = env
          self
        end

        # Marks the builder to inherit unset variables from the host `ENV`.
        #
        # Returns `self`.
        def inherit_env : self
          @inherit_env = true
          self
        end

        # Sets a custom `ExitHandler` for guest exit requests and returns `self`.
        #
        # - `handler`: `ExitHandler` implementation to invoke on `proc_exit`.
        def exit_handler(handler : ExitHandler) : self
          @exit_handler = handler
          self
        end

        # Registers a callback block to handle guest exit requests and returns `self`.
        #
        # - `&block`: Block receiving the exit code (`Int32`) and returning `NoReturn`.
        def on_exit(&block : Int32 -> NoReturn) : self
          @exit_handler = CallbackExitHandler.new(&block)
          self
        end

        # Finalizes configuration and returns a new `CLI::Component`.
        def build : Component
          # Build final environment
          final_env = @env.dup
          if @inherit_env
            ENV.each { |k, v| final_env[k] = v unless final_env.has_key?(k) }
          end

          Component.new(
            stdin: @stdin || ::IO::Memory.new, # Empty by default
            stdout: @stdout || STDOUT,
            stderr: @stderr || STDERR,
            args: @args,
            env: final_env,
            exit_handler: @exit_handler || ExceptionExitHandler.new
          )
        end
      end
    end

    # Legacy exit helper for terminating a Preview 1 guest with an exit status code.
    #
    # ```
    # exit_helper = Awsm::WASI::Preview1::CLI::Exit.new
    # ```
    class Exit
      # Exits the guest with the given `code` by raising `ExitException`.
      #
      # - `code`: Unsigned 32-bit exit status code.
      def exit(code : UInt32)
        raise ExitException.new(code.to_i)
      end
    end
  end
end
