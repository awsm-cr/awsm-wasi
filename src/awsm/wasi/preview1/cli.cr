require "./types"
require "../common/io"
require "../common/resource_table"

module Awsm::WASI::Preview1
  # WASI cli interface (Preview2)
  # Provides command-line environment functionality
  module CLI
    # Exception raised when WASI program calls exit
    class ExitException < Exception
      getter code : Int32

      def initialize(@code : Int32)
        super("WASI exit: #{@code}")
      end
    end

    # Abstract base for exit handlers
    abstract class ExitHandler
      abstract def exit(code : Int32) : NoReturn
    end

    # Default: raises exception (for embedding)
    class ExceptionExitHandler < ExitHandler
      def exit(code : Int32) : NoReturn
        raise ExitException.new(code)
      end
    end

    # Actually exits the process
    class ProcessExitHandler < ExitHandler
      def exit(code : Int32) : NoReturn
        ::exit(code)
      end
    end

    # Custom callback handler
    class CallbackExitHandler < ExitHandler
      def initialize(&@callback : Int32 -> NoReturn)
      end

      def exit(code : Int32) : NoReturn
        @callback.call(code)
      end
    end

    # Environment variables
    class Environment
      @env : Hash(String, String)
      @args : Array(String)

      def initialize(args : Array(String)? = nil, env : Hash(String, String)? = nil)
        @args = args || ARGV
        @env = env || ENV.to_h
      end

      # Get all environment variables as list of key=value strings
      def get_environment : Array(String)
        @env.map { |k, v| "#{k}=#{v}" }
      end

      # Get a specific environment variable
      def get_var(name : String) : String?
        @env[name]?
      end

      # Get all arguments
      def get_arguments : Array(String)
        @args
      end
    end

    # Standard streams (stdin, stdout, stderr)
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

      def stdin_handle : UInt32
        @stdin_handle
      end

      def stdout_handle : UInt32
        @stdout_handle
      end

      def stderr_handle : UInt32
        @stderr_handle
      end

      # Get the underlying IO objects for direct access
      def stdin_io : ::IO
        @stdin_io
      end

      def stdout_io : ::IO
        @stdout_io
      end

      def stderr_io : ::IO
        @stderr_io
      end

      # Get stdin stream
      def get_stdin : IO::InputStream
        @stdin.get!(@stdin_handle)
      end

      # Get stdout stream
      def get_stdout : IO::OutputStream
        @stdout.get!(@stdout_handle)
      end

      # Get stderr stream
      def get_stderr : IO::OutputStream
        @stderr.get!(@stderr_handle)
      end
    end

    # CLI Component - encapsulates all CLI-related configuration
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

      def self.build : Builder
        Builder.new
      end

      def self.default : Component
        Builder.new.inherit_stdio.build
      end

      # Delegate to underlying streams
      def write_stdout(data : Bytes) : Int32
        stdout.write(data)
        stdout.flush
        data.size.to_i
      end

      def write_stderr(data : Bytes) : Int32
        stderr.write(data)
        stderr.flush
        data.size.to_i
      end

      def read_stdin(max_bytes : Int32) : Bytes
        buffer = Bytes.new(max_bytes)
        bytes_read = stdin.read(buffer)
        buffer[0, bytes_read]
      end

      class Builder
        @stdin : ::IO?
        @stdout : ::IO?
        @stderr : ::IO?
        @args : Array(String)
        @env : Hash(String, String)
        @inherit_env : Bool
        @exit_handler : ExitHandler?

        def initialize
          @stdin = nil
          @stdout = nil
          @stderr = nil
          @args = [] of String
          @env = {} of String => String
          @inherit_env = false
          @exit_handler = nil
        end

        # Stream configuration
        def stdin(io : ::IO) : self
          @stdin = io
          self
        end

        def stdout(io : ::IO) : self
          @stdout = io
          self
        end

        def stderr(io : ::IO) : self
          @stderr = io
          self
        end

        def inherit_stdio : self
          @stdin = STDIN
          @stdout = STDOUT
          @stderr = STDERR
          self
        end

        # Arguments
        def args(args : Array(String)) : self
          @args = args
          self
        end

        # Environment
        def env(env : Hash(String, String)) : self
          @env = env
          self
        end

        def inherit_env : self
          @inherit_env = true
          self
        end

        # Exit behavior
        def exit_handler(handler : ExitHandler) : self
          @exit_handler = handler
          self
        end

        def on_exit(&block : Int32 -> NoReturn) : self
          @exit_handler = CallbackExitHandler.new(&block)
          self
        end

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

    # Exit functionality
    class Exit
      # Exit the process with the given code
      # In CLI context, this raises an exception to be caught by the CLI
      # In embedded context, this terminates the host process
      def exit(code : UInt32)
        raise ExitException.new(code.to_i)
      end
    end
  end
end
