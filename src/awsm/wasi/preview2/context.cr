# WASI Preview 2 Context
#
# This file implements the WASI Preview 2 (0.2.0) context, which provides
# access to all WASI Preview 2 interfaces using the component model.
#
# Preview 2 improvements over Preview 1:
# - Explicit resource management with handles
# - Pollable I/O for async operations
# - More modular interface design
# - Better error handling

require "vfs"
require "vsock"
require "./interfaces/io/poll"
require "./interfaces/clocks/subscription"

# WASI Preview 2 (`wasi:*@0.2.0`) component model host implementation.
#
# Provides resource-based interfaces for CLI, streams, polling, clocks,
# random numbers, virtualized filesystem (`VFS`), and sockets (`VSock`).
#
# ```
# ctx = Awsm::WASI::Preview2::Context.build
#   .args(["app"])
#   .memory_fs
#   .build
# ```
module Awsm::WASI::Preview2
  # WASI Preview 2 (`0.2.0`) execution context.
  #
  # The main entry point for WASI 0.2 host functionality. Manages resource tables
  # for `wasi:io/streams@0.2.0`, `wasi:io/poll@0.2.0`, `wasi:clocks/*@0.2.0`,
  # `wasi:filesystem/types@0.2.0`, `wasi:cli/*@0.2.0`, and `wasi:sockets/*@0.2.0`.
  #
  # ## Features
  # - Resource-based API with explicit handle lifetime management
  # - Stream I/O with pollable support for async operations
  # - Virtualized file system access via `VFS` with capability-based preopens
  # - Environment variables, command-line arguments, and initial CWD
  # - Monotonic/wall clocks and pollable timer subscriptions
  #
  # ## Usage
  #
  # ```
  # ctx = Awsm::WASI::Preview2::Context.build
  #   .args(["myapp", "arg1"])
  #   .inherit_env
  #   .inherit_stdio
  #   .local_fs
  #   .build
  #
  # ctx.stdout.write("Hello!\n".to_slice)
  # ctx.stdout.flush
  # ```
  class Context
    # Stream resources
    @input_streams : WASI::ResourceTable(Interfaces::IO::InputStream)
    @output_streams : WASI::ResourceTable(Interfaces::IO::OutputStream)

    # Filesystem resources
    @filesystem : WASI::ResourceTable(Interfaces::Filesystem::FileDescriptor)
    @preopens : Array(Interfaces::Filesystem::PreopenedDirectory)

    # Pollables and subscriptions
    @pollables : Hash(UInt32, Interfaces::IO::Pollable)
    @clock_subscriptions : Hash(UInt32, Interfaces::Clocks::ClockSubscription)
    @next_pollable_handle : UInt32

    # Standard stream handles
    getter stdin_handle : UInt32
    getter stdout_handle : UInt32
    getter stderr_handle : UInt32

    # Environment and arguments
    getter args : Array(String)
    getter env : Hash(String, String)
    getter initial_cwd : String?
    getter vfs : VFS::FileSystem
    getter tcp_network : VSock::TCP::Network
    getter udp_network : VSock::UDP::Network
    getter filesystem : WASI::ResourceTable(Interfaces::Filesystem::FileDescriptor)
    getter preopens : Array(Interfaces::Filesystem::PreopenedDirectory)

    # Creates a new WASI Preview 2 `Context`.
    #
    # - `args`: Command-line arguments exposed via `wasi:cli/environment@0.2.0`.
    # - `env`: Environment variables map.
    # - `stdin`: Readable `::IO` for standard input (defaults to `STDIN`).
    # - `stdout`: Writable `::IO` for standard output (defaults to `STDOUT`).
    # - `stderr`: Writable `::IO` for standard error (defaults to `STDERR`).
    # - `initial_cwd`: Optional initial working directory path.
    # - `vfs`: Virtual filesystem provider (defaults to `VFS.local`).
    # - `tcp_network`: Virtual TCP socket network (defaults to `VSock::TCP.system`).
    # - `udp_network`: Virtual UDP socket network (defaults to `VSock::UDP.system`).
    def initialize(
      @args : Array(String) = [] of String,
      @env : Hash(String, String) = {} of String => String,
      stdin : ::IO = STDIN,
      stdout : ::IO = STDOUT,
      stderr : ::IO = STDERR,
      @initial_cwd : String? = nil,
      vfs : VFS::FileSystem? = nil,
      tcp_network : VSock::TCP::Network? = nil,
      udp_network : VSock::UDP::Network? = nil,
    )
      # Initialize VFS (default to local filesystem)
      @vfs = vfs || VFS.local

      # Initialize socket networks (default to system sockets)
      @tcp_network = tcp_network || VSock::TCP.system
      @udp_network = udp_network || VSock::UDP.system

      # Initialize resource tables
      @input_streams = WASI::ResourceTable(Interfaces::IO::InputStream).new
      @output_streams = WASI::ResourceTable(Interfaces::IO::OutputStream).new
      @filesystem = WASI::ResourceTable(Interfaces::Filesystem::FileDescriptor).new
      @preopens = [] of Interfaces::Filesystem::PreopenedDirectory

      # Initialize pollables and subscriptions
      @pollables = {} of UInt32 => Interfaces::IO::Pollable
      @clock_subscriptions = {} of UInt32 => Interfaces::Clocks::ClockSubscription
      @next_pollable_handle = 1000_u32 # Start at 1000 to avoid conflicts with streams

      # Create standard streams
      @stdin_handle = @input_streams.add(Interfaces::IO::InputStream.new(0_u32, stdin))
      @stdout_handle = @output_streams.add(Interfaces::IO::OutputStream.new(1_u32, stdout))
      @stderr_handle = @output_streams.add(Interfaces::IO::OutputStream.new(2_u32, stderr))
    end

    # Get an input stream by handle
    def get_input_stream(handle : UInt32) : Interfaces::IO::InputStream?
      @input_streams.get(handle)
    end

    # Get an output stream by handle
    def get_output_stream(handle : UInt32) : Interfaces::IO::OutputStream?
      @output_streams.get(handle)
    end

    # Returns the standard input `Interfaces::IO::InputStream` resource.
    def stdin : Interfaces::IO::InputStream
      @input_streams.get(@stdin_handle).not_nil!
    end

    # Returns the standard output `Interfaces::IO::OutputStream` resource.
    def stdout : Interfaces::IO::OutputStream
      @output_streams.get(@stdout_handle).not_nil!
    end

    # Returns the standard error `Interfaces::IO::OutputStream` resource.
    def stderr : Interfaces::IO::OutputStream
      @output_streams.get(@stderr_handle).not_nil!
    end

    # Context-bound WASI Preview 2 interface implementations.
    #
    # ```
    # env_iface = ctx.environment
    # env_iface.get_arguments
    # ```
    module InterfaceImpl
      # Context-bound implementation of `wasi:cli/environment@0.2.0`.
      #
      # ```
      # env = ctx.environment
      # env.get_environment
      # ```
      class Environment
        # Creates an environment interface bound to `ctx`.
        #
        # - `ctx`: Owning `Preview2::Context`.
        def initialize(@ctx : Context)
        end

        # Returns the context's environment variables map (`wasi:cli/environment@0.2.0`).
        def get_environment : Hash(String, String)
          @ctx.env
        end

        # Returns the context's command-line arguments (`wasi:cli/environment@0.2.0`).
        def get_arguments : Array(String)
          @ctx.args
        end

        # Returns the context's initial working directory, or `nil` if unset.
        def initial_cwd : String?
          @ctx.initial_cwd
        end
      end
    end

    # Get environment interface
    def environment : InterfaceImpl::Environment
      InterfaceImpl::Environment.new(self)
    end

    # Add a preopened directory
    def add_preopen(path : String) : WASI::Result(UInt32, WASI::Errno)
      begin
        # Verify the directory exists and is accessible using VFS
        unless @vfs.provider.directory?(path)
          return WASI::Result(UInt32, WASI::Errno).err(WASI::Errno::NoEnt)
        end

        # Create a directory descriptor
        fd = Interfaces::Filesystem::FileDescriptor.new(
          path,
          Interfaces::Filesystem::DescriptorType::Directory,
          Interfaces::Filesystem::DescriptorFlags::Read,
          @vfs
        )
        handle = @filesystem.add(fd)

        # Track the preopen
        @preopens << Interfaces::Filesystem::PreopenedDirectory.new(path, handle)

        WASI::Result(UInt32, WASI::Errno).ok(handle)
      rescue ex : File::NotFoundError
        WASI::Result(UInt32, WASI::Errno).err(WASI::Errno::NoEnt)
      rescue ex : File::AccessDeniedError
        WASI::Result(UInt32, WASI::Errno).err(WASI::Errno::Access)
      rescue ex
        WASI::Result(UInt32, WASI::Errno).err(WASI::Errno::Io)
      end
    end

    # Open a file
    def open_file(path : String, flags : Interfaces::Filesystem::OpenFlags, mode : Interfaces::Filesystem::Permissions = Interfaces::Filesystem::Permissions::None) : WASI::Result(UInt32, WASI::Errno)
      begin
        # Determine Crystal open mode from WASI flags
        crystal_mode = ""
        descriptor_flags = Interfaces::Filesystem::DescriptorFlags::None

        if flags.includes?(Interfaces::Filesystem::OpenFlags::Create)
          if flags.includes?(Interfaces::Filesystem::OpenFlags::Exclusive)
            crystal_mode = "x"
            descriptor_flags |= Interfaces::Filesystem::DescriptorFlags::Write
          elsif flags.includes?(Interfaces::Filesystem::OpenFlags::Truncate)
            crystal_mode = "w"
            descriptor_flags |= Interfaces::Filesystem::DescriptorFlags::Write
          else
            crystal_mode = "a+"
            descriptor_flags |= Interfaces::Filesystem::DescriptorFlags::Read | Interfaces::Filesystem::DescriptorFlags::Write
          end
        else
          if flags.includes?(Interfaces::Filesystem::OpenFlags::Truncate)
            crystal_mode = "w"
            descriptor_flags |= Interfaces::Filesystem::DescriptorFlags::Write
          else
            crystal_mode = "r"
            descriptor_flags |= Interfaces::Filesystem::DescriptorFlags::Read
          end
        end

        # Open file using VFS
        io = @vfs.provider.open(path, crystal_mode)
        fd = Interfaces::Filesystem::FileDescriptor.new(io, path, descriptor_flags, @vfs)
        handle = @filesystem.add(fd)

        WASI::Result(UInt32, WASI::Errno).ok(handle)
      rescue ex : File::NotFoundError
        WASI::Result(UInt32, WASI::Errno).err(WASI::Errno::NoEnt)
      rescue ex : File::AccessDeniedError
        WASI::Result(UInt32, WASI::Errno).err(WASI::Errno::Access)
      rescue ex : File::AlreadyExistsError
        WASI::Result(UInt32, WASI::Errno).err(WASI::Errno::Exist)
      rescue ex
        WASI::Result(UInt32, WASI::Errno).err(WASI::Errno::Io)
      end
    end

    # Open a directory
    def open_dir(path : String) : WASI::Result(UInt32, WASI::Errno)
      begin
        # Verify directory exists using VFS
        unless @vfs.provider.directory?(path)
          return WASI::Result(UInt32, WASI::Errno).err(WASI::Errno::NoEnt)
        end

        # Create directory descriptor (no IO handle needed)
        fd = Interfaces::Filesystem::FileDescriptor.new(
          path,
          Interfaces::Filesystem::DescriptorType::Directory,
          Interfaces::Filesystem::DescriptorFlags::Read,
          @vfs
        )
        handle = @filesystem.add(fd)

        WASI::Result(UInt32, WASI::Errno).ok(handle)
      rescue ex : File::NotFoundError
        WASI::Result(UInt32, WASI::Errno).err(WASI::Errno::NoEnt)
      rescue ex : File::AccessDeniedError
        WASI::Result(UInt32, WASI::Errno).err(WASI::Errno::Access)
      rescue ex
        WASI::Result(UInt32, WASI::Errno).err(WASI::Errno::Io)
      end
    end

    # Get file stat
    def file_stat(fd_handle : UInt32) : WASI::Result(Interfaces::Filesystem::FileStat, WASI::Errno)
      fd = @filesystem.get(fd_handle)
      return WASI::Result(Interfaces::Filesystem::FileStat, WASI::Errno).err(WASI::Errno::BadF) unless fd
      fd.stat
    end

    # Read from file descriptor
    def file_read(fd_handle : UInt32, max_bytes : UInt64) : WASI::Result(Bytes, WASI::Errno)
      fd = @filesystem.get(fd_handle)
      return WASI::Result(Bytes, WASI::Errno).err(WASI::Errno::BadF) unless fd
      fd.read(max_bytes)
    end

    # Write to file descriptor
    def file_write(fd_handle : UInt32, data : Bytes) : WASI::Result(UInt64, WASI::Errno)
      fd = @filesystem.get(fd_handle)
      return WASI::Result(UInt64, WASI::Errno).err(WASI::Errno::BadF) unless fd
      fd.write(data)
    end

    # Read directory entries
    def read_dir(fd_handle : UInt32) : WASI::Result(Array(Interfaces::Filesystem::DirectoryEntry), WASI::Errno)
      fd = @filesystem.get(fd_handle)
      return WASI::Result(Array(Interfaces::Filesystem::DirectoryEntry), WASI::Errno).err(WASI::Errno::BadF) unless fd
      fd.read_dir
    end

    # Close file descriptor
    def close_fd(fd_handle : UInt32) : WASI::Result(Nil, WASI::Errno)
      fd = @filesystem.remove(fd_handle)
      return WASI::Result(Nil, WASI::Errno).err(WASI::Errno::BadF) unless fd
      fd.close
      WASI::Result(Nil, WASI::Errno).ok(nil)
    end

    # Allocate a new pollable handle
    def allocate_pollable_handle : UInt32
      handle = @next_pollable_handle
      @next_pollable_handle += 1
      handle
    end

    # Register a clock subscription
    def register_clock_subscription(handle : UInt32, subscription : Interfaces::Clocks::ClockSubscription) : Nil
      @clock_subscriptions[handle] = subscription
      @pollables[handle] = subscription.pollable
    end

    # Get a pollable by handle
    def get_pollable(handle : UInt32) : Interfaces::IO::Pollable?
      @pollables[handle]?
    end

    # Get multiple pollables by handles
    def get_pollables(handles : Array(UInt32)) : Array(Interfaces::IO::Pollable)
      handles.compact_map { |h| @pollables[h]? }
    end

    # Remove a pollable (cleanup when done)
    def remove_pollable(handle : UInt32) : Nil
      @pollables.delete(handle)
      @clock_subscriptions.delete(handle)
    end

    # Poll a list of pollables
    def poll(handles : Array(UInt32)) : Array(UInt32)
      pollables = get_pollables(handles)
      return [] of UInt32 if pollables.empty?

      ready_indices = Interfaces::IO.poll_list(pollables)

      # Map back to handles
      ready_indices.map { |idx| handles[idx] }
    end

    # Builder for constructing WASI Preview 2 contexts.
    #
    # Provides a fluent interface for configuring streams, environment,
    # virtualized file systems, and socket providers before constructing a `Context`.
    #
    # ```
    # ctx = Awsm::WASI::Preview2::Context::Builder.new
    #   .args(["myapp", "--verbose"])
    #   .inherit_env
    #   .inherit_stdio
    #   .initial_cwd("/workspace")
    #   .memory_fs
    #   .build
    # ```
    class Builder
      @args : Array(String) = [] of String
      @env : Hash(String, String) = {} of String => String
      @stdin : ::IO = STDIN
      @stdout : ::IO = STDOUT
      @stderr : ::IO = STDERR
      @initial_cwd : String? = nil
      @vfs : VFS::FileSystem? = nil
      @tcp_network : VSock::TCP::Network? = nil
      @udp_network : VSock::UDP::Network? = nil

      # Sets the command-line arguments to `args` and returns `self`.
      #
      # - `args`: Array of argument strings.
      def args(args : Array(String)) : self
        @args = args
        self
      end

      # Sets the environment variables to `env` and returns `self`.
      #
      # - `env`: Hash mapping variable names to values.
      def env(env : Hash(String, String)) : self
        @env = env
        self
      end

      # Copies all current host `ENV` variables into the context and returns `self`.
      def inherit_env : self
        @env = ENV.to_h
        self
      end

      # Sets the standard input stream to `io` and returns `self`.
      #
      # - `io`: Readable `::IO` for `stdin`.
      def stdin(io : ::IO) : self
        @stdin = io
        self
      end

      # Sets the standard output stream to `io` and returns `self`.
      #
      # - `io`: Writable `::IO` for `stdout`.
      def stdout(io : ::IO) : self
        @stdout = io
        self
      end

      # Sets the standard error stream to `io` and returns `self`.
      #
      # - `io`: Writable `::IO` for `stderr`.
      def stderr(io : ::IO) : self
        @stderr = io
        self
      end

      # Configures `stdin`, `stdout`, and `stderr` to inherit host stdio and returns `self`.
      def inherit_stdio : self
        @stdin = STDIN
        @stdout = STDOUT
        @stderr = STDERR
        self
      end

      # Sets the initial working directory path exposed via `wasi:cli/environment@0.2.0`.
      #
      # - `path`: Initial working directory path.
      # Returns `self`.
      def initial_cwd(path : String) : self
        @initial_cwd = path
        self
      end

      # Set VFS provider (defaults to local filesystem)
      def vfs(filesystem : VFS::FileSystem) : self
        @vfs = filesystem
        self
      end

      # Use local filesystem (default)
      def local_fs : self
        @vfs = VFS.local
        self
      end

      # Use in-memory filesystem (isolated, safe for testing)
      def memory_fs : self
        @vfs = VFS.memory
        self
      end

      # Set TCP network
      def tcp(network : VSock::TCP::Network) : self
        @tcp_network = network
        self
      end

      # Set UDP network
      def udp(network : VSock::UDP::Network) : self
        @udp_network = network
        self
      end

      # Use system sockets (default)
      def system_sockets : self
        @tcp_network = VSock::TCP.system
        @udp_network = VSock::UDP.system
        self
      end

      # Use in-memory sockets (isolated, safe for testing)
      def memory_sockets : self
        @tcp_network = VSock::TCP.memory
        @udp_network = VSock::UDP.memory
        self
      end

      # Use in-memory sockets with shared gateway
      def memory_sockets(gateway : VSock::Memory::Gateway) : self
        @tcp_network = VSock::TCP.memory(gateway)
        @udp_network = VSock::UDP.memory(gateway)
        self
      end

      # Constructs and returns a configured `Preview2::Context`.
      def build : Context
        Context.new(
          args: @args,
          env: @env,
          stdin: @stdin,
          stdout: @stdout,
          stderr: @stderr,
          initial_cwd: @initial_cwd,
          vfs: @vfs,
          tcp_network: @tcp_network,
          udp_network: @udp_network
        )
      end
    end

    # Create a new builder
    def self.build : Builder
      Builder.new
    end
  end
end
