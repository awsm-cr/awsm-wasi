require "vfs"
require "vsock"
require "./types"
require "../common/resource_table"
require "../common/io"
require "./cli"
require "./filesystem"

# WASI Preview 1 (`wasi_snapshot_preview1`) implementation.
#
# Provides the stable WASI Preview 1 host runtime including capability-based
# filesystem access via `VFS`, standard I/O, environment variables, arguments,
# and virtualized networking via `VSock`.
#
# ```
# ctx = Awsm::WASI::Preview1::Context.build
#   .default_cli
#   .memory_fs
#   .build
# ```
module Awsm::WASI::Preview1
  VERSION = "snapshot1" # WASI Preview 1

  # WASI Preview 1 Context.
  #
  # The main entry point for `wasi_snapshot_preview1` host functionality, providing:
  # - File system operations with capability-based preopened directories
  # - Standard I/O streams (`stdin`, `stdout`, `stderr`)
  # - Environment variables and command-line arguments
  # - Process exit handling
  #
  # ## Usage
  #
  # ```
  # # Using the builder pattern (recommended)
  # ctx = Awsm::WASI::Preview1::Context.build
  #   .default_cli # Use system stdio and environment
  #   .local_fs    # Use local file system
  #   .build
  #
  # # Add preopened directories for file access
  # ctx.add_preopen("/tmp")
  #
  # # Access streams
  # ctx.write_stdout("Hello, WASI!".to_slice)
  #
  # # Legacy constructor
  # ctx = Awsm::WASI::Preview1::Context.new(
  #   args: ["program", "arg1"],
  #   env: {"VAR" => "value"},
  #   preopen_dirs: ["/tmp"]
  # )
  # ```
  #
  # ## Security Model
  #
  # WASI uses capability-based security. File system access is granted explicitly
  # through "preopened directories" - directories that the host makes available
  # to the WebAssembly module. The module can only access files within these
  # preopened directories and their subdirectories.
  class Context
    # Components - nil means not available
    getter cli : CLI::Component?

    # Internal state built from components (for backward compat)
    @environment : CLI::Environment?
    @streams : CLI::StandardStreams?
    @exit : CLI::Exit?
    getter filesystem : ResourceTable(Filesystem::FileDescriptor)
    getter preopens : Array(Filesystem::PreopenedDirectory)
    getter vfs : VFS::FileSystem
    getter tcp_network : VSock::TCP::Network
    getter udp_network : VSock::UDP::Network

    # Legacy constructor for backward compatibility
    #
    # Creates a WASI context with the specified configuration. For new code,
    # prefer using the builder pattern via `Context.build`.
    #
    # ## Parameters
    # - `args`: Command-line arguments (defaults to empty array)
    # - `env`: Environment variables (defaults to empty hash)
    # - `preopen_dirs`: Directories to make accessible (defaults to none)
    # - `vfs`: Virtual file system provider (defaults to local filesystem)
    # - `tcp_network`: TCP socket network (defaults to system sockets)
    # - `udp_network`: UDP socket network (defaults to system sockets)
    def initialize(args : Array(String)? = nil, env : Hash(String, String)? = nil, preopen_dirs : Array(String)? = nil, vfs : VFS::FileSystem? = nil, tcp_network : VSock::TCP::Network? = nil, udp_network : VSock::UDP::Network? = nil)
      # Build CLI component from legacy args
      @cli = CLI::Component.build
        .inherit_stdio
        .args(args || [] of String)
        .env(env || {} of String => String)
        .inherit_env
        .build

      # Build internal state from CLI component
      build_internal_state

      # Initialize VFS (default to local filesystem)
      @vfs = vfs || VFS.local

      # Initialize socket networks (default to system sockets)
      @tcp_network = tcp_network || VSock::TCP.system
      @udp_network = udp_network || VSock::UDP.system

      @filesystem = ResourceTable(Filesystem::FileDescriptor).new
      @preopens = [] of Filesystem::PreopenedDirectory

      # Setup preopened directories
      if preopen_dirs
        preopen_dirs.each do |path|
          add_preopen(path)
        end
      end
    end

    # Component-based constructor
    protected def initialize(@cli : CLI::Component?, vfs : VFS::FileSystem? = nil, tcp_network : VSock::TCP::Network? = nil, udp_network : VSock::UDP::Network? = nil)
      build_internal_state if @cli

      # Initialize VFS (default to local filesystem)
      @vfs = vfs || VFS.local

      # Initialize socket networks (default to system sockets)
      @tcp_network = tcp_network || VSock::TCP.system
      @udp_network = udp_network || VSock::UDP.system

      @filesystem = ResourceTable(Filesystem::FileDescriptor).new
      @preopens = [] of Filesystem::PreopenedDirectory
    end

    # Create a new builder for constructing a WASI context
    #
    # The builder pattern provides a flexible way to configure all aspects
    # of the WASI environment before creating the context.
    #
    # ```
    # ctx = Context.build
    #   .default_cli
    #   .memory_fs
    #   .build
    # ```
    def self.build : Builder
      Builder.new
    end

    # Check if CLI component is available
    #
    # Returns `true` if the context has CLI functionality (stdio, args, env).
    def has_cli? : Bool
      !@cli.nil?
    end

    # Returns the legacy `CLI::Environment` wrapper for backward compatibility.
    #
    # Raises `NilAssertionError` if the context was built without a CLI component.
    def environment : CLI::Environment
      @environment.not_nil!
    end

    # Returns the legacy `CLI::StandardStreams` wrapper for backward compatibility.
    #
    # Raises `NilAssertionError` if the context was built without a CLI component.
    def streams : CLI::StandardStreams
      @streams.not_nil!
    end

    # Returns the legacy `CLI::Exit` helper for backward compatibility.
    #
    # Raises `NilAssertionError` if the context was built without a CLI component.
    def exit : CLI::Exit
      @exit.not_nil!
    end

    private def build_internal_state
      # Build legacy internal state from CLI component for backward compat
      cli = @cli
      return unless cli

      @streams = CLI::StandardStreams.new(cli.stdin, cli.stdout, cli.stderr)
      @environment = CLI::Environment.new(cli.args, cli.env)
      @exit = CLI::Exit.new
    end

    # Get command-line arguments
    def get_arguments : Array(String)
      @cli.try(&.args) || [] of String
    end

    # Get environment variables
    def get_environment : Array(String)
      cli = @cli
      return [] of String unless cli
      cli.env.map { |k, v| "#{k}=#{v}" }
    end

    # Write to stdout using CLI component
    def write_stdout(data : Bytes) : Int32
      @cli.try(&.write_stdout(data)) || 0
    end

    # Write to stderr using CLI component
    def write_stderr(data : Bytes) : Int32
      @cli.try(&.write_stderr(data)) || 0
    end

    # Get stdin handle
    def stdin : UInt32
      streams.stdin_handle
    end

    # Get stdout handle
    def stdout : UInt32
      streams.stdout_handle
    end

    # Get stderr handle
    def stderr : UInt32
      streams.stderr_handle
    end

    # Read from an input stream
    def read(stream_handle : UInt32, max_bytes : UInt64) : Result(Bytes, StreamError)
      stream = streams.stdin.get(stream_handle)
      return Result(Bytes, StreamError).err(StreamError::Closed) unless stream
      stream.read(max_bytes)
    end

    # Write to an output stream
    def write(stream_handle : UInt32, data : Bytes) : Result(UInt64, StreamError)
      # Try stdout first
      stream = streams.stdout.get(stream_handle)
      # Try stderr if not in stdout
      stream ||= streams.stderr.get(stream_handle)
      return Result(UInt64, StreamError).err(StreamError::Closed) unless stream
      stream.write(data)
    end

    # Flush an output stream
    def flush(stream_handle : UInt32) : Result(Nil, StreamError)
      stream = streams.stdout.get(stream_handle)
      stream ||= streams.stderr.get(stream_handle)
      return Result(Nil, StreamError).err(StreamError::Closed) unless stream
      stream.flush
    end

    # Exit the process
    def exit(code : UInt32)
      cli = @cli
      if cli
        cli.exit_handler.exit(code.to_i)
      else
        raise CLI::ExitException.new(code.to_i)
      end
    end

    # Add a preopened directory
    def add_preopen(path : String) : Result(UInt32, Errno)
      begin
        # Verify the directory exists and is accessible using VFS
        unless @vfs.provider.directory?(path)
          return Result(UInt32, Errno).err(Errno::NoEnt)
        end

        # Create a directory descriptor (no IO handle needed for directories)
        fd = Filesystem::FileDescriptor.new(
          path,
          Filesystem::DescriptorType::Directory,
          Filesystem::DescriptorFlags::Read,
          @vfs
        )
        handle = @filesystem.add(fd)

        # Track the preopen
        @preopens << Filesystem::PreopenedDirectory.new(path, handle)

        Result(UInt32, Errno).ok(handle)
      rescue ex : File::NotFoundError
        Result(UInt32, Errno).err(Errno::NoEnt)
      rescue ex : File::AccessDeniedError
        Result(UInt32, Errno).err(Errno::Access)
      rescue ex
        Result(UInt32, Errno).err(Errno::Io)
      end
    end

    # Open a file
    def open_file(path : String, flags : Filesystem::OpenFlags, mode : Filesystem::Permissions = Filesystem::Permissions::None) : Result(UInt32, Errno)
      begin
        # Determine Crystal open mode from WASI flags
        crystal_mode = ""
        descriptor_flags = Filesystem::DescriptorFlags::None

        if flags.includes?(Filesystem::OpenFlags::Create)
          if flags.includes?(Filesystem::OpenFlags::Exclusive)
            crystal_mode = "x"
            descriptor_flags |= Filesystem::DescriptorFlags::Write
          elsif flags.includes?(Filesystem::OpenFlags::Truncate)
            crystal_mode = "w"
            descriptor_flags |= Filesystem::DescriptorFlags::Write
          else
            crystal_mode = "a+"
            descriptor_flags |= Filesystem::DescriptorFlags::Read | Filesystem::DescriptorFlags::Write
          end
        else
          if flags.includes?(Filesystem::OpenFlags::Truncate)
            crystal_mode = "w"
            descriptor_flags |= Filesystem::DescriptorFlags::Write
          else
            crystal_mode = "r"
            descriptor_flags |= Filesystem::DescriptorFlags::Read
          end
        end

        # Open file using VFS
        io = @vfs.provider.open(path, crystal_mode)
        fd = Filesystem::FileDescriptor.new(io, path, descriptor_flags, @vfs)
        handle = @filesystem.add(fd)

        Result(UInt32, Errno).ok(handle)
      rescue ex : File::NotFoundError
        Result(UInt32, Errno).err(Errno::NoEnt)
      rescue ex : File::AccessDeniedError
        Result(UInt32, Errno).err(Errno::Access)
      rescue ex : File::AlreadyExistsError
        Result(UInt32, Errno).err(Errno::Exist)
      rescue ex
        Result(UInt32, Errno).err(Errno::Io)
      end
    end

    # Open a directory
    def open_dir(path : String) : Result(UInt32, Errno)
      begin
        # Verify directory exists using VFS
        unless @vfs.provider.directory?(path)
          return Result(UInt32, Errno).err(Errno::NoEnt)
        end

        # Create directory descriptor (no IO handle needed)
        fd = Filesystem::FileDescriptor.new(
          path,
          Filesystem::DescriptorType::Directory,
          Filesystem::DescriptorFlags::Read,
          @vfs
        )
        handle = @filesystem.add(fd)

        Result(UInt32, Errno).ok(handle)
      rescue ex : File::NotFoundError
        Result(UInt32, Errno).err(Errno::NoEnt)
      rescue ex : File::AccessDeniedError
        Result(UInt32, Errno).err(Errno::Access)
      rescue ex
        Result(UInt32, Errno).err(Errno::Io)
      end
    end

    # Get file stat
    def file_stat(fd_handle : UInt32) : Result(Filesystem::FileStat, Errno)
      fd = @filesystem.get(fd_handle)
      return Result(Filesystem::FileStat, Errno).err(Errno::BadF) unless fd
      fd.stat
    end

    # Read from file descriptor
    def file_read(fd_handle : UInt32, max_bytes : UInt64) : Result(Bytes, Errno)
      fd = @filesystem.get(fd_handle)
      return Result(Bytes, Errno).err(Errno::BadF) unless fd
      fd.read(max_bytes)
    end

    # Write to file descriptor
    def file_write(fd_handle : UInt32, data : Bytes) : Result(UInt64, Errno)
      fd = @filesystem.get(fd_handle)
      return Result(UInt64, Errno).err(Errno::BadF) unless fd
      fd.write(data)
    end

    # Read directory entries
    def read_dir(fd_handle : UInt32) : Result(Array(Filesystem::DirectoryEntry), Errno)
      fd = @filesystem.get(fd_handle)
      return Result(Array(Filesystem::DirectoryEntry), Errno).err(Errno::BadF) unless fd
      fd.read_dir
    end

    # Close file descriptor
    def close_fd(fd_handle : UInt32) : Result(Nil, Errno)
      fd = @filesystem.remove(fd_handle)
      return Result(Nil, Errno).err(Errno::BadF) unless fd
      fd.close
      Result(Nil, Errno).ok(nil)
    end

    # Seek in file descriptor
    def file_seek(fd_handle : UInt32, offset : Int64, whence : ::IO::Seek) : Result(UInt64, Errno)
      fd = @filesystem.get(fd_handle)
      return Result(UInt64, Errno).err(Errno::BadF) unless fd
      fd.seek(offset, whence)
    end

    # Get current position in file
    def file_tell(fd_handle : UInt32) : Result(UInt64, Errno)
      fd = @filesystem.get(fd_handle)
      return Result(UInt64, Errno).err(Errno::BadF) unless fd
      fd.tell
    end

    # Create directory
    def path_create_directory(path : String) : Result(Nil, Errno)
      begin
        @vfs.provider.mkdir(path, File::Permissions.new(0o755))
        Result(Nil, Errno).ok(nil)
      rescue ex : File::AlreadyExistsError
        Result(Nil, Errno).err(Errno::Exist)
      rescue ex : File::AccessDeniedError
        Result(Nil, Errno).err(Errno::Access)
      rescue ex
        Result(Nil, Errno).err(Errno::Io)
      end
    end

    # Remove directory
    def path_remove_directory(path : String) : Result(Nil, Errno)
      begin
        @vfs.provider.rmdir(path)
        Result(Nil, Errno).ok(nil)
      rescue ex : File::NotFoundError
        Result(Nil, Errno).err(Errno::NoEnt)
      rescue ex : File::AccessDeniedError
        Result(Nil, Errno).err(Errno::Access)
      rescue ex
        Result(Nil, Errno).err(Errno::Io)
      end
    end

    # Unlink/delete file
    def path_unlink_file(path : String) : Result(Nil, Errno)
      begin
        @vfs.provider.delete_file(path)
        Result(Nil, Errno).ok(nil)
      rescue ex : File::NotFoundError
        Result(Nil, Errno).err(Errno::NoEnt)
      rescue ex : File::AccessDeniedError
        Result(Nil, Errno).err(Errno::Access)
      rescue ex
        Result(Nil, Errno).err(Errno::Io)
      end
    end

    # Rename file or directory
    def path_rename(old_path : String, new_path : String) : Result(Nil, Errno)
      begin
        # VFS doesn't have rename, so we need to use File.rename
        # This is a limitation - in a full implementation we'd add rename to VFS
        File.rename(old_path, new_path)
        Result(Nil, Errno).ok(nil)
      rescue ex : File::NotFoundError
        Result(Nil, Errno).err(Errno::NoEnt)
      rescue ex : File::AccessDeniedError
        Result(Nil, Errno).err(Errno::Access)
      rescue ex : File::AlreadyExistsError
        Result(Nil, Errno).err(Errno::Exist)
      rescue ex
        Result(Nil, Errno).err(Errno::Io)
      end
    end

    # Get file stat by path
    def path_filestat_get(path : String) : Result(Filesystem::FileStat, Errno)
      begin
        vfs_info = @vfs.provider.info(path)
        stat = Filesystem::FileStat.new(
          size: vfs_info.size.to_u64,
          atim: vfs_info.modification_time.to_unix_ns.to_u64,
          mtim: vfs_info.modification_time.to_unix_ns.to_u64,
          ctim: vfs_info.modification_time.to_unix_ns.to_u64,
          file_type: vfs_file_type_to_wasi(vfs_info.type),
          nlink: 1_u64,
          dev: 0_u64,
          ino: 0_u64
        )
        Result(Filesystem::FileStat, Errno).ok(stat)
      rescue ex : File::NotFoundError
        Result(Filesystem::FileStat, Errno).err(Errno::NoEnt)
      rescue ex : File::AccessDeniedError
        Result(Filesystem::FileStat, Errno).err(Errno::Access)
      rescue ex
        Result(Filesystem::FileStat, Errno).err(Errno::Io)
      end
    end

    # Convert VFS file type to WASI DescriptorType
    private def vfs_file_type_to_wasi(type : File::Type) : Filesystem::DescriptorType
      case type
      when File::Type::File
        Filesystem::DescriptorType::RegularFile
      when File::Type::Directory
        Filesystem::DescriptorType::Directory
      when File::Type::Symlink
        Filesystem::DescriptorType::SymbolicLink
      when File::Type::CharacterDevice
        Filesystem::DescriptorType::CharDevice
      when File::Type::BlockDevice
        Filesystem::DescriptorType::BlockDevice
      when File::Type::Socket
        Filesystem::DescriptorType::SocketStream
      else
        Filesystem::DescriptorType::Unknown
      end
    end

    # Builder for constructing WASI Preview 1 contexts with custom components.
    #
    # Provides a fluent interface for configuring CLI behavior, virtualized
    # file system access, and socket providers before constructing a `Context`.
    #
    # ```
    # ctx = Awsm::WASI::Preview1::Context::Builder.new
    #   .cli { |b| b.args(["myapp", "arg1"]).inherit_env.inherit_stdio }
    #   .local_fs
    #   .system_sockets
    #   .build
    # ```
    class Builder
      @cli : CLI::Component?
      @vfs : VFS::FileSystem?
      @tcp_network : VSock::TCP::Network?
      @udp_network : VSock::UDP::Network?

      # Creates a new `Context::Builder` with default (unset) component options.
      def initialize
        @cli = nil
        @vfs = nil
        @tcp_network = nil
        @udp_network = nil
      end

      # Add pre-built CLI component
      def cli(component : CLI::Component) : self
        @cli = component
        self
      end

      # Configure CLI inline with block
      def cli(&block : CLI::Component::Builder -> _) : self
        builder = CLI::Component::Builder.new
        block.call(builder)
        @cli = builder.build
        self
      end

      # Use default CLI (system stdio, inherited env)
      def default_cli : self
        @cli = CLI::Component.default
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

      # Constructs and returns a configured `Preview1::Context`.
      def build : Context
        Context.new(cli: @cli, vfs: @vfs, tcp_network: @tcp_network, udp_network: @udp_network)
      end
    end
  end
end
