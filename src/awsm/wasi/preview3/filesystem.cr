require "vfs"

# WASI Preview 3 (`wasi:*@0.3.0`) fiber-native async component model implementation.
module Awsm::WASI::Preview3
  # WASI 0.3 Filesystem interfaces:
  # - `wasi:filesystem/types@0.3.0`
  # - `wasi:filesystem/preopens@0.3.0`
  #
  # Fully virtualized through `VFS` (`VFS.memory` for sandboxed isolation or `VFS.local`),
  # using WASI 0.3 `AsyncStream(UInt8)` and `AsyncFuture` instead of WASI 0.2 `wasi:io`.
  #
  # ```
  # vfs = VFS.memory
  # dir = Awsm::WASI::Preview3::Filesystem::Descriptor.new(vfs, "/", is_directory: true)
  # file = dir.open_at("hello.txt", create: true).unwrap
  # ```
  module Filesystem
    # WASI 0.3 descriptor type (`wasi:filesystem/types@0.3.0#descriptor-type`).
    #
    # ```
    # dt = Awsm::WASI::Preview3::Filesystem::DescriptorType::RegularFile
    # dt.regular_file? # => true
    # ```
    enum DescriptorType : UInt8
      Unknown      = 0
      BlockDevice  = 1
      CharDevice   = 2
      Directory    = 3
      RegularFile  = 4
      SocketDgram  = 5
      SocketStream = 6
      SymbolicLink = 7
    end

    # Metadata returned by `Descriptor#stat` (`wasi:filesystem/types@0.3.0#descriptor-stat`).
    #
    # ```
    # stat = Awsm::WASI::Preview3::Filesystem::DescriptorStat.new(
    #   Awsm::WASI::Preview3::Filesystem::DescriptorType::RegularFile, 42_u64
    # )
    # stat.size # => 42_u64
    # ```
    struct DescriptorStat
      getter type : DescriptorType
      getter size : UInt64

      # Creates a new `DescriptorStat`.
      #
      # - `type`: Entry `DescriptorType`.
      # - `size`: Size in bytes.
      def initialize(@type : DescriptorType, @size : UInt64)
      end
    end

    # Single directory entry yielded by `Descriptor#read_directory`
    # (`wasi:filesystem/types@0.3.0#directory-entry`).
    #
    # ```
    # entry = Awsm::WASI::Preview3::Filesystem::DirectoryEntry.new(
    #   Awsm::WASI::Preview3::Filesystem::DescriptorType::RegularFile, "notes.txt"
    # )
    # ```
    struct DirectoryEntry
      getter type : DescriptorType
      getter name : String

      # Creates a new `DirectoryEntry`.
      #
      # - `type`: Entry `DescriptorType`.
      # - `name`: Entry basename.
      def initialize(@type : DescriptorType, @name : String)
      end
    end

    # WASI 0.3 `descriptor` resource (`wasi:filesystem/types@0.3.0#descriptor`)
    # backed by `VFS::FileSystem`.
    #
    # Supports stream-based reads/writes (`read_via_stream`, `write_via_stream`),
    # sandboxed relative path traversal (`open_at`, `create_directory_at`,
    # `unlink_file_at`), `stat`, and streaming `read_directory`.
    #
    # ```
    # dir = Awsm::WASI::Preview3::Filesystem::Descriptor.new(VFS.memory, "/", is_directory: true)
    # file = dir.open_at("greeting.txt", create: true).unwrap
    # stream = Awsm::Component::AsyncRuntime::AsyncStream(UInt8).from_bytes("hi".to_slice)
    # file.write_via_stream(stream)
    # ```
    class Descriptor
      getter path : String
      getter vfs : VFS::FileSystem
      getter? is_directory : Bool

      # Creates a new WASI 0.3 `Descriptor` for `path` in `vfs`.
      #
      # - `vfs`: Backing `VFS::FileSystem`.
      # - `path`: Absolute path inside `vfs`.
      # - `is_directory`: `true` if this descriptor represents a directory.
      def initialize(@vfs : VFS::FileSystem, @path : String, @is_directory : Bool = false)
      end

      # `read-via-stream(offset: filesize) -> tuple<stream<u8>, future<result<_, error-code>>>`
      def read_via_stream(offset : UInt64 = 0_u64) : {Component::AsyncRuntime::AsyncStream(UInt8), Component::AsyncRuntime::AsyncFuture(Awsm::WASI::Result(Nil, Awsm::WASI::Errno))}
        done = Component::AsyncRuntime::AsyncFuture(Awsm::WASI::Result(Nil, Awsm::WASI::Errno)).new

        if @is_directory
          stream = Component::AsyncRuntime::AsyncStream(UInt8).from_bytes(Bytes.empty)
          done.resolve(Awsm::WASI::Result(Nil, Awsm::WASI::Errno).err(Awsm::WASI::Errno::IsDir))
          return {stream, done}
        end

        begin
          data = @vfs.provider.read(@path).to_slice
          slice = offset < data.size ? data[offset.to_i32..] : Bytes.empty
          stream = Component::AsyncRuntime::AsyncStream(UInt8).from_bytes(slice)
          done.resolve(Awsm::WASI::Result(Nil, Awsm::WASI::Errno).ok(nil))
          {stream, done}
        rescue File::NotFoundError
          stream = Component::AsyncRuntime::AsyncStream(UInt8).from_bytes(Bytes.empty)
          done.resolve(Awsm::WASI::Result(Nil, Awsm::WASI::Errno).err(Awsm::WASI::Errno::NoEnt))
          {stream, done}
        rescue
          stream = Component::AsyncRuntime::AsyncStream(UInt8).from_bytes(Bytes.empty)
          done.resolve(Awsm::WASI::Result(Nil, Awsm::WASI::Errno).err(Awsm::WASI::Errno::Io))
          {stream, done}
        end
      end

      # `async func write-via-stream(data: stream<u8>, offset: filesize) -> result<_, error-code>`
      def write_via_stream(stream : Component::AsyncRuntime::AsyncStream(UInt8), offset : UInt64 = 0_u64) : Awsm::WASI::Result(Nil, Awsm::WASI::Errno)
        return Awsm::WASI::Result(Nil, Awsm::WASI::Errno).err(Awsm::WASI::Errno::IsDir) if @is_directory

        incoming = stream.collect_bytes
        existing = @vfs.provider.exists?(@path) ? @vfs.provider.read(@path).to_slice : Bytes.empty

        if offset == 0 && incoming.size >= existing.size
          @vfs.provider.write(@path, incoming)
        else
          new_size = Math.max(existing.size, offset.to_i32 + incoming.size)
          buf = Bytes.new(new_size)
          existing.copy_to(buf) unless existing.empty?
          incoming.copy_to(buf + offset.to_i32) unless incoming.empty?
          @vfs.provider.write(@path, buf)
        end
        Awsm::WASI::Result(Nil, Awsm::WASI::Errno).ok(nil)
      rescue
        Awsm::WASI::Result(Nil, Awsm::WASI::Errno).err(Awsm::WASI::Errno::Io)
      end

      # `async func stat() -> result<descriptor-stat, error-code>`
      def stat : Awsm::WASI::Result(DescriptorStat, Awsm::WASI::Errno)
        return Awsm::WASI::Result(DescriptorStat, Awsm::WASI::Errno).err(Awsm::WASI::Errno::NoEnt) unless @vfs.provider.exists?(@path)
        info = @vfs.provider.info(@path)
        dtype = info.directory? ? DescriptorType::Directory : DescriptorType::RegularFile
        Awsm::WASI::Result(DescriptorStat, Awsm::WASI::Errno).ok(DescriptorStat.new(dtype, info.size.to_u64))
      rescue
        Awsm::WASI::Result(DescriptorStat, Awsm::WASI::Errno).err(Awsm::WASI::Errno::Io)
      end

      # `async func open-at(path: string, create: bool = false, truncate: bool = false) -> result<descriptor, error-code>`
      def open_at(rel_path : String, create : Bool = false, truncate : Bool = false) : Awsm::WASI::Result(Descriptor, Awsm::WASI::Errno)
        full_path = resolve_subpath(rel_path)
        return Awsm::WASI::Result(Descriptor, Awsm::WASI::Errno).err(Awsm::WASI::Errno::Access) unless full_path

        if !@vfs.provider.exists?(full_path)
          if create
            @vfs.provider.write(full_path, Bytes.empty)
          else
            return Awsm::WASI::Result(Descriptor, Awsm::WASI::Errno).err(Awsm::WASI::Errno::NoEnt)
          end
        elsif truncate && !@vfs.provider.directory?(full_path)
          @vfs.provider.write(full_path, Bytes.empty)
        end

        is_dir = @vfs.provider.directory?(full_path)
        Awsm::WASI::Result(Descriptor, Awsm::WASI::Errno).ok(Descriptor.new(@vfs, full_path, is_dir))
      rescue
        Awsm::WASI::Result(Descriptor, Awsm::WASI::Errno).err(Awsm::WASI::Errno::Io)
      end

      # `read-directory() -> tuple<stream<directory-entry>, future<result<_, error-code>>>`
      def read_directory : {Component::AsyncRuntime::AsyncStream(DirectoryEntry), Component::AsyncRuntime::AsyncFuture(Awsm::WASI::Result(Nil, Awsm::WASI::Errno))}
        stream = Component::AsyncRuntime::AsyncStream(DirectoryEntry).new(64)
        done = Component::AsyncRuntime::AsyncFuture(Awsm::WASI::Result(Nil, Awsm::WASI::Errno)).new

        spawn do
          begin
            if !@is_directory
              stream.close_writable
              done.resolve(Awsm::WASI::Result(Nil, Awsm::WASI::Errno).err(Awsm::WASI::Errno::NotDir))
            else
              @vfs.provider.children(@path).each do |name|
                child_path = @path == "/" ? "/#{name}" : "#{@path}/#{name}"
                dtype = @vfs.provider.directory?(child_path) ? DescriptorType::Directory : DescriptorType::RegularFile
                break unless stream.write(DirectoryEntry.new(dtype, name))
              end
              stream.close_writable
              done.resolve(Awsm::WASI::Result(Nil, Awsm::WASI::Errno).ok(nil))
            end
          rescue
            stream.close_writable
            done.resolve(Awsm::WASI::Result(Nil, Awsm::WASI::Errno).err(Awsm::WASI::Errno::Io))
          end
        end

        {stream, done}
      end

      # Creates a subdirectory at `rel_path` relative to this directory descriptor.
      #
      # Maps to `wasi:filesystem/types@0.3.0#create-directory-at`.
      # Returns `Result.err(Errno::Access)` if `rel_path` attempts to escape the sandbox.
      #
      # - `rel_path`: Relative path of the directory to create.
      def create_directory_at(rel_path : String) : Awsm::WASI::Result(Nil, Awsm::WASI::Errno)
        full_path = resolve_subpath(rel_path)
        return Awsm::WASI::Result(Nil, Awsm::WASI::Errno).err(Awsm::WASI::Errno::Access) unless full_path
        @vfs.provider.mkdir(full_path, File::Permissions.new(0o755))
        Awsm::WASI::Result(Nil, Awsm::WASI::Errno).ok(nil)
      rescue
        Awsm::WASI::Result(Nil, Awsm::WASI::Errno).err(Awsm::WASI::Errno::Io)
      end

      # Deletes the file at `rel_path` relative to this directory descriptor.
      #
      # Maps to `wasi:filesystem/types@0.3.0#unlink-file-at`.
      # Returns `Result.err(Errno::Access)` if `rel_path` escapes the sandbox, or
      # `Result.err(Errno::NoEnt)` if the target file does not exist.
      #
      # - `rel_path`: Relative path of the file to remove.
      def unlink_file_at(rel_path : String) : Awsm::WASI::Result(Nil, Awsm::WASI::Errno)
        full_path = resolve_subpath(rel_path)
        return Awsm::WASI::Result(Nil, Awsm::WASI::Errno).err(Awsm::WASI::Errno::Access) unless full_path
        return Awsm::WASI::Result(Nil, Awsm::WASI::Errno).err(Awsm::WASI::Errno::NoEnt) unless @vfs.provider.exists?(full_path)
        @vfs.provider.delete_file(full_path)
        Awsm::WASI::Result(Nil, Awsm::WASI::Errno).ok(nil)
      rescue
        Awsm::WASI::Result(Nil, Awsm::WASI::Errno).err(Awsm::WASI::Errno::Io)
      end

      # Sandbox path resolution: prevents directory traversal (`..`) outside the preopened root
      private def resolve_subpath(rel_path : String) : String?
        return nil if rel_path.starts_with?("/")
        parts = [] of String
        rel_path.split('/').each do |part|
          next if part.empty? || part == "."
          if part == ".."
            return nil if parts.empty?
            parts.pop
          else
            parts << part
          end
        end
        base = @path.rstrip('/')
        parts.empty? ? (base.empty? ? "/" : base) : "#{base}/#{parts.join('/')}"
      end
    end
  end
end
