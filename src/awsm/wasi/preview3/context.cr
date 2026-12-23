require "vfs"
require "vsock"
require "./clocks"
require "./random"
require "./cli"
require "./filesystem"
require "./sockets"

module Awsm::WASI::Preview3
  # WASI 0.3 (Preview 3) execution context.
  #
  # Provides full WASI 0.3 system interfaces with:
  # - Pure Crystal Fiber-native async (`AsyncStream`, `AsyncFuture`, `WaitableSet`)
  # - Virtualized filesystem via `VFS` (`VFS.memory` or `VFS.local`)
  # - Virtualized networking via `VSock` (`VSock.memory` or `VSock.system`)
  class Context
    getter environment : CLI::Environment
    getter stdio : CLI::Stdio
    getter vfs : VFS::FileSystem
    getter vsock : VSock::TCP::Network
    getter preopens : Array({Filesystem::Descriptor, String})

    def initialize(
      @environment : CLI::Environment = CLI::Environment.new,
      @stdio : CLI::Stdio = CLI::Stdio.new,
      @vfs : VFS::FileSystem = VFS.memory,
      @vsock : VSock::TCP::Network = VSock::TCP.memory,
      @preopens : Array({Filesystem::Descriptor, String}) = [] of {Filesystem::Descriptor, String},
    )
    end

    def new_tcp_socket : Sockets::TcpSocket
      Sockets::TcpSocket.new(@vsock)
    end

    def self.build : Builder
      Builder.new
    end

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

      def args(args : Array(String)) : self
        @args = args
        self
      end

      def env(env : Hash(String, String)) : self
        @env = env
        self
      end

      def initial_cwd(cwd : String) : self
        @initial_cwd = cwd
        self
      end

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

      def vfs(fs : VFS::FileSystem) : self
        @vfs = fs
        self
      end

      def memory_fs : self
        @vfs = VFS.memory
        self
      end

      def local_fs(root : String = "/") : self
        @vfs = VFS.local(root)
        self
      end

      def vsock(net : VSock::TCP::Network) : self
        @vsock = net
        self
      end

      def memory_sockets : self
        @vsock = VSock::TCP.memory
        self
      end

      def preopen(guest_path : String, vfs_path : String? = nil) : self
        @preopen_paths << {guest_path, vfs_path || guest_path}
        self
      end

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
