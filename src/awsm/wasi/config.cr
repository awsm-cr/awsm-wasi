require "random/secure"
require "./fs/host_directory"
require "./fs/vfs_directory"

module Awsm::WASI
  # Everything a guest may reach, shared by all WASI versions.
  #
  # A new configuration grants nothing: no arguments, environment, files or
  # network, empty stdin, and discarded output.
  #
  # ```
  # config = Awsm::WASI::Config.new
  # config.args = ["tool", "--fast"]
  # config.env["LANG"] = "C"
  # config.stdout = STDOUT
  # config.preopen("/data", host: "./data", read_only: true)
  # config.preopen("/scratch", vfs: VFS.memory)
  # ```
  class Config
    # A directory granted to the guest under *path*.
    record Preopen, path : String, directory : FS::Directory, read_only : Bool

    # Program arguments, starting with the program name.
    property args : Array(String) = [] of String

    property env : Hash(String, String) = {} of String => String

    # The directory a component should resolve relative paths against, if it asks.
    # It says nothing about what the component may open.
    property cwd : String?

    # Standard streams. nil is an empty stdin or a discarded output.
    property stdin : ::IO?
    property stdout : ::IO?
    property stderr : ::IO?

    getter preopens : Array(Preopen) = [] of Preopen

    # Listening sockets handed to preview1 guests, numbered after the preopens.
    getter listeners : Array(VSock::TCP::Server) = [] of VSock::TCP::Server

    # Networks sockets are created on. nil, the default, denies network access.
    property tcp : VSock::TCP::Network?
    property udp : VSock::UDP::Network?

    # Whether sockets of components may wait for whoever contacts them: listen for
    # TCP connections, or be bound to a certain address or UDP port. Connecting
    # needs a network only.
    property? allow_listen : Bool = true

    # Whether components may look up names with the resolver of `#tcp`. A query can
    # carry data to whoever answers it, even if the rules of a filtering network
    # then refuse every address in the answer.
    property? allow_name_lookup : Bool = true

    # Wall clock shown to the guest.
    property wall_clock : -> Time = -> { Time.utc }

    # Monotonic clock shown to the guest, which must never go back. nil is the time
    # since the guest started. Waiting takes real time in any case.
    property monotonic_clock : (-> Time::Span)?

    # Sources of random bytes. Only *secure_random* backs cryptographic calls.
    property secure_random : Random = Random::Secure
    property insecure_random : Random = Random.new

    # Upper bound on simultaneously open descriptors or resources per guest.
    property max_descriptors : Int32 = 1024

    # How many threads a preview1 program may have besides its first. It can only
    # start threads if this is not 0, see `Preview1::Threads`.
    property max_threads : Int32 = 0

    # Where programs that may start threads run. With a
    # `Fiber::ExecutionContext::Parallel`, their threads run on several of the
    # operating system's. nil, the default, is where the program is called from.
    #
    # The host's own functions, clocks, sources of random numbers and streams that
    # the guest uses are then called from several threads at once.
    property thread_context : Fiber::ExecutionContext?

    # Grants a host directory. *host* must exist.
    def preopen(path : String, *, host : String, read_only : Bool = false) : self
      preopen(path, FS::HostDirectory.open(host), read_only: read_only)
    end

    # Grants the directory *from* of a virtual filesystem.
    def preopen(path : String, *, vfs : ::VFS::FileSystem, from : String = "/", read_only : Bool = false) : self
      preopen(path, FS::VFSDirectory.open(vfs, from), read_only: read_only)
    end

    # Grants an already opened directory capability.
    def preopen(path : String, directory : FS::Directory, *, read_only : Bool = false) : self
      check_text("preopen path", path)
      @preopens << Preopen.new(path, directory, read_only)
      self
    end

    # Hands a bound server to a preview1 guest.
    def listen(server : VSock::TCP::Server) : self
      @listeners << server
      self
    end

    # :nodoc:
    # Nanoseconds on the monotonic clock of a guest that started at *started*.
    def monotonic_time(started : Time::Instant) : UInt64
      (@monotonic_clock.try(&.call) || Time.instant - started).total_nanoseconds.to_u64
    end

    # Raises `ArgumentError` for arguments or variables no guest could receive.
    def validate : Nil
      args.each { |arg| check_text("argument", arg) }
      cwd.try { |path| check_text("initial directory", path) }
      env.each do |key, value|
        check_text("environment variable", key)
        check_text("environment variable", value)
        raise ArgumentError.new("invalid environment variable name: #{key.inspect}") if key.empty? || key.includes?('=')
      end
    end

    private def check_text(kind : String, text : String) : Nil
      raise ArgumentError.new("#{kind} contains NUL: #{text.inspect}") if text.to_slice.includes?(0_u8)
    end
  end

  # Raised to unwind a guest that asked to exit. *code* is what it passed.
  class Exit < Error::Base
    getter code : UInt32

    def initialize(@code : UInt32)
      super("guest exited with code #{code}")
    end
  end
end
