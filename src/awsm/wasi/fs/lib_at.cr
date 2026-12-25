require "c/fcntl"
require "c/dirent"
require "c/sys/stat"

{% if flag?(:unix) %}
  # :nodoc:
  # Directory-relative system calls missing from Crystal's `LibC`.
  lib LibAwsmAt
    {% if flag?(:darwin) %}
      AT_SYMLINK_NOFOLLOW = 0x20
      AT_REMOVEDIR        = 0x80
      O_DIRECTORY         = 0x100000
      O_NOCTTY            =  0x20000
      UTIME_NOW           = -1
      UTIME_OMIT          = -2
    {% elsif flag?(:linux) %}
      AT_SYMLINK_NOFOLLOW = 0x100
      AT_REMOVEDIR        = 0x200
      O_DIRECTORY         = {{ flag?(:aarch64) || flag?(:arm) ? 0o40000 : 0o200000 }}
      O_NOCTTY            = 0o400
      UTIME_NOW           = 0x3fffffff
      UTIME_OMIT          = 0x3ffffffe
    {% else %}
      {% raise "awsm-wasi host directories support Linux and macOS only" %}
    {% end %}

    {% if flag?(:darwin) && flag?(:x86_64) %}
      fun fstatat = "fstatat$INODE64"(dirfd : LibC::Int, path : LibC::Char*, stat : LibC::Stat*, flags : LibC::Int) : LibC::Int
      fun fdopendir = "fdopendir$INODE64"(fd : LibC::Int) : LibC::DIR*
    {% else %}
      fun fstatat(dirfd : LibC::Int, path : LibC::Char*, stat : LibC::Stat*, flags : LibC::Int) : LibC::Int
      fun fdopendir(fd : LibC::Int) : LibC::DIR*
    {% end %}

    fun openat(dirfd : LibC::Int, path : LibC::Char*, flags : LibC::Int, ...) : LibC::Int
    fun mkdirat(dirfd : LibC::Int, path : LibC::Char*, mode : LibC::ModeT) : LibC::Int
    fun unlinkat(dirfd : LibC::Int, path : LibC::Char*, flags : LibC::Int) : LibC::Int
    fun renameat(from : LibC::Int, name : LibC::Char*, to : LibC::Int, new_name : LibC::Char*) : LibC::Int
    fun linkat(from : LibC::Int, name : LibC::Char*, to : LibC::Int, new_name : LibC::Char*, flags : LibC::Int) : LibC::Int
    fun symlinkat(target : LibC::Char*, dirfd : LibC::Int, name : LibC::Char*) : LibC::Int
    fun readlinkat(dirfd : LibC::Int, name : LibC::Char*, buffer : UInt8*, size : LibC::SizeT) : LibC::SSizeT
    fun pwrite(fd : LibC::Int, buffer : UInt8*, size : LibC::SizeT, offset : LibC::OffT) : LibC::SSizeT
    {% if flag?(:linux) %}
      # Returns the error instead of setting `errno`.
      fun posix_fallocate(fd : LibC::Int, offset : LibC::OffT, length : LibC::OffT) : LibC::Int
    {% end %}
  end
{% end %}
