require "sync/rw_lock"
require "./lib_at"
require "./types"
require "../system_error"

{% if flag?(:darwin) && flag?(:x86_64) %}
  # Crystal's bindings for Intel Macs predate these functions.
  lib LibC
    fun futimens(fd : Int, times : Timespec[2]) : Int
    fun utimensat(fd : Int, path : Char*, times : Timespec[2], flag : Int) : Int
  end
{% end %}

module Awsm::WASI::FS
  # An owned operating-system file descriptor. The read lock keeps the number
  # from being closed, and so reused, while a system call is using it.
  # :nodoc:
  class HostHandle
    def initialize(@fd : LibC::Int)
      @lock = Sync::RWLock.new
    end

    # Yields the descriptor; raises `BadDescriptor` once closed.
    def use(& : LibC::Int -> T) : T forall T
      @lock.read { yield checked }
    end

    # Like `#use`, but excludes every other user for the duration.
    def exclusive(& : LibC::Int -> T) : T forall T
      @lock.write { yield checked }
    end

    def close : Nil
      @lock.write do
        fd, @fd = @fd, -1
        LibC.close(fd) unless fd < 0
      end
    end

    def finalize
      LibC.close(@fd) unless @fd < 0
    end

    def stat : Metadata
      use do |fd|
        stat = uninitialized LibC::Stat
        HostHandle.check(LibC.fstat(fd, pointerof(stat)))
        HostHandle.metadata(stat)
      end
    end

    def set_times(accessed : Time | TimeUpdate, modified : Time | TimeUpdate) : Nil
      times = HostHandle.timespecs(accessed, modified)
      use { |fd| HostHandle.check(LibC.futimens(fd, times)) }
    end

    def sync(data_only : Bool) : Nil
      use do |fd|
        {% if flag?(:linux) %}
          HostHandle.check(data_only ? LibC.fdatasync(fd) : LibC.fsync(fd))
        {% else %}
          HostHandle.check(LibC.fsync(fd))
        {% end %}
      end
    end

    private def checked : LibC::Int
      raise SystemError.new(ErrorCode::BadDescriptor) if @fd < 0
      @fd
    end

    # Returns *result* or raises the current `errno`.
    def self.check(result : T) : T forall T
      raise SystemError.from_errno if result == -1
      result
    end

    def self.metadata(stat : LibC::Stat) : Metadata
      Metadata.new(
        type: file_type(stat.st_mode),
        size: stat.st_size.to_u64!,
        links: stat.st_nlink.to_u64!,
        inode: stat.st_ino.to_u64!,
        device: stat.st_dev.to_u64!,
        accessed: time(timestamp(stat, st_atim)),
        modified: time(timestamp(stat, st_mtim)),
        changed: time(timestamp(stat, st_ctim)))
    end

    def self.timespecs(accessed : Time | TimeUpdate, modified : Time | TimeUpdate) : StaticArray(LibC::Timespec, 2)
      StaticArray[timespec(accessed), timespec(modified)]
    end

    private def self.timespec(value : Time | TimeUpdate) : LibC::Timespec
      spec = LibC::Timespec.new
      case value
      in Time
        spec.tv_sec = typeof(spec.tv_sec).new(value.to_unix)
        spec.tv_nsec = typeof(spec.tv_nsec).new(value.nanosecond)
      in TimeUpdate
        spec.tv_nsec = typeof(spec.tv_nsec).new(value.now? ? LibAwsmAt::UTIME_NOW : LibAwsmAt::UTIME_OMIT)
      end
      spec
    end

    private macro timestamp(stat, field)
      {% if flag?(:darwin) %}
        {{stat}}.{{field}}espec
      {% else %}
        {{stat}}.{{field}}
      {% end %}
    end

    private def self.time(spec : LibC::Timespec) : Time?
      Time.unix(spec.tv_sec) + spec.tv_nsec.nanoseconds
    rescue ArgumentError | OverflowError
      nil
    end

    private def self.file_type(mode) : FileType
      case mode & LibC::S_IFMT
      when LibC::S_IFBLK  then FileType::BlockDevice
      when LibC::S_IFCHR  then FileType::CharacterDevice
      when LibC::S_IFDIR  then FileType::Directory
      when LibC::S_IFIFO  then FileType::Fifo
      when LibC::S_IFLNK  then FileType::SymbolicLink
      when LibC::S_IFREG  then FileType::RegularFile
      when LibC::S_IFSOCK then FileType::Socket
      else                     FileType::Unknown
      end
    end
  end
end
