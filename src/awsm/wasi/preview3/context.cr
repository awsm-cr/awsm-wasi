require "vfs"
require "vsock"
require "./clocks"
require "./random"
require "./cli"
require "./filesystem"
require "./sockets"

# WASI Preview 3 (`wasi:*@0.3.0`) fiber-native async component model implementation.
#
# Provides `Context`, `CLI`, `Clocks`, `Filesystem`, `Random`, and `Sockets`
# using Crystal fibers, `AsyncStream`, `AsyncFuture`, `VFS`, and `VSock`.
#
# ```
# ctx = Awsm::WASI::Preview3::Context.build
#   .args(["app"])
#   .memory_fs
#   .preopen("/work")
#   .build
# ```
module Awsm::WASI::Preview3
  # WASI 0.3 (Preview 3) execution context.
  #
  # Aggregates all WASI 0.3 system interfaces:
  # - Pure Crystal Fiber-native async (`AsyncStream`, `AsyncFuture`, `WaitableSet`)
  # - Virtualized filesystem via `VFS` (`VFS.memory` or `VFS.local`)
  # - Virtualized networking via `VSock` (`VSock::TCP.memory` or `VSock::TCP.system`)
  # - Preopened directory descriptors (`wasi:filesystem/preopens@0.3.0`)
  #
  # ```
  # ctx = Awsm::WASI::Preview3::Context.build
  #   .args(["worker"])
  #   .env({"MODE" => "async"})
  #   .memory_fs
  #   .memory_sockets
  #   .preopen("/data")
  #   .build
  # ```
  class Context
    getter environment : CLI::Environment
    getter stdio : CLI::Stdio
    getter vfs : VFS::FileSystem
    getter vsock : VSock::TCP::Network
    getter preopens : Array({Filesystem::Descriptor, String})

    # Creates a new WASI 0.3 `Context`.
    #
    # - `environment`: CLI environment (`wasi:cli/environment@0.3.0`).
    # - `stdio`: Stream-based standard I/O (`wasi:cli/stdin|stdout|stderr@0.3.0`).
    # - `vfs`: Backing `VFS::FileSystem` (defaults to `VFS.memory`).
    # - `vsock`: Backing `VSock::TCP::Network` (defaults to `VSock::TCP.memory`).
    # - `preopens`: Preopened `{Filesystem::Descriptor, guest_path}` pairs.
    def initialize(
      @environment : CLI::Environment = CLI::Environment.new,
      @stdio : CLI::Stdio = CLI::Stdio.new,
      @vfs : VFS::FileSystem = VFS.memory,
      @vsock : VSock::TCP::Network = VSock::TCP.memory,
      @preopens : Array({Filesystem::Descriptor, String}) = [] of {Filesystem::Descriptor, String},
    )
    end

    # Allocates a new WASI 0.3 `Sockets::TcpSocket` bound to this context's `vsock` network.
    #
    # ```
    # sock = ctx.new_tcp_socket
    # ```
    def new_tcp_socket : Sockets::TcpSocket
      Sockets::TcpSocket.new(@vsock)
    end

    # Returns a new fluent `Builder` for constructing a `Preview3::Context`.
    #
    # ```
    # ctx = Awsm::WASI::Preview3::Context.build.memory_fs.build
    # ```
    def self.build : Builder
      Builder.new
    end

    # Fluent builder for configuring and constructing a `Preview3::Context`.
    #
    # ```
    # ctx = Awsm::WASI::Preview3::Context::Builder.new
    #   .args(["app"])
    #   .memory_fs
    #   .preopen("/tmp")
    #   .build
    # ```
    class Builder
      @args = [] of String
      @env = {} of String => String
      @initial_cwd : String? = nil
      @stdin : ::IO = STDIN
      @stdout : ::IO = STDOUT
      @stderr : ::IO = STDERR
      @vfs : VFS::FileSystem = VFS.memory
      @vsock : VSock::TCP::Network = VSock::TCP.memory
      @preopen_paths = [] of {String, String}

      # Sets command-line arguments (`wasi:cli/environment@0.3.0`) and returns `self`.
      #
      # - `args`: Array of argument strings.
      def args(args : Array(String)) : self
        @args = args
        self
      end

      # Sets environment variables (`wasi:cli/environment@0.3.0`) and returns `self`.
      #
      # - `env`: Hash mapping variable names to values.
      def env(env : Hash(String, String)) : self
        @env = env
        self
      end

      # Sets the initial working directory (`wasi:cli/environment@0.3.0`) and returns `self`.
      #
      # - `cwd`: Initial working directory path.
      def initial_cwd(cwd : String) : self
        @initial_cwd = cwd
        self
      end

      # Sets the readable `::IO` backing `wasi:cli/stdin@0.3.0` and returns `self`.
      #
      # - `io`: Readable `::IO` instance.
      def stdin(io : ::IO) : self
        @stdin = io
        self
      end

      # Sets the writable `::IO` backing `wasi:cli/stdout@0.3.0` and returns `self`.
      #
      # - `io`: Writable `::IO` instance.
      def stdout(io : ::IO) : self
        @stdout = io
        self
      end

      # Sets the writable `::IO` backing `wasi:cli/stderr@0.3.0` and returns `self`.
      #
      # - `io`: Writable `::IO` instance.
      def stderr(io : ::IO) : self
        @stderr = io
        self
      end

      # Sets a custom `VFS::FileSystem` provider and returns `self`.
      #
      # - `fs`: Virtual filesystem instance.
      def vfs(fs : VFS::FileSystem) : self
        @vfs = fs
        self
      end

      # Configures an isolated in-memory `VFS.memory` filesystem and returns `self`.
      def memory_fs : self
        @vfs = VFS.memory
        self
      end

      # Configures a host-backed `VFS.local` filesystem rooted at `root` and returns `self`.
      #
      # - `root`: Host root directory path (defaults to `"/"`).
      def local_fs(root : String = "/") : self
        @vfs = VFS.local(root)
        self
      end

      # Sets a custom `VSock::TCP::Network` provider and returns `self`.
      #
      # - `net`: Virtual TCP network instance.
      def vsock(net : VSock::TCP::Network) : self
        @vsock = net
        self
      end

      # Configures an isolated in-memory `VSock::TCP.memory` network and returns `self`.
      def memory_sockets : self
        @vsock = VSock::TCP.memory
        self
      end

      # Registers a preopened directory mapping `guest_path` to `vfs_path`.
      #
      # - `guest_path`: Directory path visible to the guest component.
      # - `vfs_path`: Corresponding path inside `@vfs` (defaults to `guest_path`).
      # Returns `self`.
      def preopen(guest_path : String, vfs_path : String? = nil) : self
        @preopen_paths << {guest_path, vfs_path || guest_path}
        self
      end

      # Creates any missing preopened directories in `@vfs` and returns the built `Context`.
      def build : Context
        preopens = @preopen_paths.map do |guest, vfs_path|
          @vfs.provider.mkdir(vfs_path, File::Permissions.new(0o755)) unless @vfs.provider.exists?(vfs_path)
          {Filesystem::Descriptor.new(@vfs, vfs_path, is_directory: true), guest}
        end
        Context.new(
          environment: CLI::Environment.new(@args, @env, @initial_cwd),
          stdio: CLI::Stdio.new(@stdin, @stdout, @stderr),
          vfs: @vfs,
          vsock: @vsock,
          preopens: preopens
        )
      end
    end
  end
end
