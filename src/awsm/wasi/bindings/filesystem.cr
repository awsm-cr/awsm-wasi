require "../fs/descriptor"
require "./definition"

module Awsm::WASI::Bindings
  # How a WASI version represents the values of `wasi:filesystem`.
  abstract class FilesystemCodec
    # The WIT name of an error, or nil if there is none that fits.
    NAMES = {
      ErrorCode::Access              => "access",
      ErrorCode::BadDescriptor       => "bad-descriptor",
      ErrorCode::Busy                => "busy",
      ErrorCode::CrossDevice         => "cross-device",
      ErrorCode::Deadlock            => "deadlock",
      ErrorCode::DiskQuota           => "quota",
      ErrorCode::Exist               => "exist",
      ErrorCode::FileTooLarge        => "file-too-large",
      ErrorCode::IllegalByteSequence => "illegal-byte-sequence",
      ErrorCode::Interrupted         => "interrupted",
      ErrorCode::Invalid             => "invalid",
      ErrorCode::InvalidSeek         => "invalid-seek",
      ErrorCode::Io                  => "io",
      ErrorCode::IsDirectory         => "is-directory",
      ErrorCode::Loop                => "loop",
      ErrorCode::MessageSize         => "message-size",
      ErrorCode::NameTooLong         => "name-too-long",
      ErrorCode::NoDevice            => "no-device",
      ErrorCode::NoEntry             => "no-entry",
      ErrorCode::NoMemory            => "insufficient-memory",
      ErrorCode::NoSpace             => "insufficient-space",
      ErrorCode::NotDirectory        => "not-directory",
      ErrorCode::NotEmpty            => "not-empty",
      ErrorCode::NotPermitted        => "not-permitted",
      ErrorCode::Overflow            => "overflow",
      ErrorCode::Pipe                => "pipe",
      ErrorCode::ReadOnly            => "read-only",
      ErrorCode::TextFileBusy        => "text-file-busy",
      ErrorCode::TooManyFiles        => "insufficient-memory",
      ErrorCode::TooManyLinks        => "too-many-links",
      ErrorCode::Unsupported         => "unsupported",
    }

    TYPES = {
      FS::FileType::BlockDevice     => "block-device",
      FS::FileType::CharacterDevice => "character-device",
      FS::FileType::Directory       => "directory",
      FS::FileType::Fifo            => "fifo",
      FS::FileType::SymbolicLink    => "symbolic-link",
      FS::FileType::RegularFile     => "regular-file",
      FS::FileType::Socket          => "socket",
    }

    FLAGS = {
      FS::Descriptor::Access::Read               => "read",
      FS::Descriptor::Access::Write              => "write",
      FS::Descriptor::Access::FileIntegritySync  => "file-integrity-sync",
      FS::Descriptor::Access::DataIntegritySync  => "data-integrity-sync",
      FS::Descriptor::Access::RequestedWriteSync => "requested-write-sync",
      FS::Descriptor::Access::MutateDirectory    => "mutate-directory",
    }

    OPEN_FLAGS = {
      FS::Descriptor::OpenFlags::Create    => "create",
      FS::Descriptor::OpenFlags::Directory => "directory",
      FS::Descriptor::OpenFlags::Exclusive => "exclusive",
      FS::Descriptor::OpenFlags::Truncate  => "truncate",
    }

    abstract def error(ex : SystemError) : Value
    abstract def type(type : FS::FileType) : Value

    # A timestamp, or nil if the version cannot represent it.
    abstract def timestamp(time : Time) : Value?
    abstract def seconds(timestamp : Component::Values::Record) : Int64

    def flags(access : FS::Descriptor::Access) : Value
      V.flags(FLAGS.compact_map { |flag, name| name if access.includes?(flag) })
    end

    def access(flags : Component::Values::Flags) : FS::Descriptor::Access
      FLAGS.reduce(FS::Descriptor::Access::None) { |access, (flag, name)| flags.includes?(name) ? access | flag : access }
    end

    def open_flags(flags : Component::Values::Flags) : FS::Descriptor::OpenFlags
      OPEN_FLAGS.reduce(FS::Descriptor::OpenFlags::None) { |all, (flag, name)| flags.includes?(name) ? all | flag : all }
    end

    def stat(stat : FS::Metadata) : Value
      V.record({
        "type"                        => type(stat.type),
        "link-count"                  => stat.links,
        "size"                        => stat.size,
        "data-access-timestamp"       => V.option(stat.accessed.try { |time| timestamp(time) }),
        "data-modification-timestamp" => V.option(stat.modified.try { |time| timestamp(time) }),
        "status-change-timestamp"     => V.option(stat.changed.try { |time| timestamp(time) }),
      } of String => Value)
    end

    def entry(entry : FS::Entry) : Value
      V.record({"type" => type(entry.type), "name" => entry.name} of String => Value)
    end

    def hash(parts : {UInt64, UInt64}) : Value
      V.record({"lower" => parts[0], "upper" => parts[1]})
    end

    # Decodes a `new-timestamp`.
    def update(value : Value) : Time | FS::TimeUpdate
      variant = value.as(Component::Values::Variant)
      case variant.name
      when "no-change" then FS::TimeUpdate::Keep
      when "now"       then FS::TimeUpdate::Now
      else
        timestamp = variant.payload.as(Component::Values::Record)
        time(seconds(timestamp), timestamp["nanoseconds"].as(UInt32))
      end
    end

    # A whole second or more of nanoseconds counts on top of the seconds.
    private def time(seconds : Int64, nanoseconds : UInt32) : Time
      Time.unix(seconds) + nanoseconds.nanoseconds
    rescue ArgumentError | OverflowError
      raise SystemError.new(ErrorCode::Overflow, "timestamp out of range")
    end
  end

  # The functions of `descriptor` that are the same in every version.
  module FilesystemInterfaces
    extend self

    def descriptor(definition : Definition, kind : ResourceKind(FS::Descriptor), codec : FilesystemCodec) : Nil
      definition.resource("descriptor", kind)
      whole_object(definition, kind, codec)
      beneath(definition, kind, codec)
    end

    def preopens(linker : Component::Linker, version : String, kind : ResourceKind(FS::Descriptor)) : Nil
      linker.interface("wasi:filesystem/preopens@#{version}") do |interface|
        definition = Definition.new(interface)
        definition.resource("descriptor", kind)
        definition.func("get-directories") do |call|
          V.list(call.host.config.preopens.map do |preopen|
            access = FS::Descriptor::Access::Read
            access |= FS::Descriptor::Access::MutateDirectory unless preopen.read_only
            V.tuple(kind.own(call.host, FS::Descriptor.new(preopen.directory.dup, access)), preopen.path)
          end)
        end
      end
    end

    private def whole_object(definition, kind, codec) : Nil
      definition.fallible("[method]descriptor.advise") { |call| kind.get(call[0]).advise }
      definition.fallible("[method]descriptor.sync-data") { |call| kind.get(call[0]).sync(data_only: true) }
      definition.fallible("[method]descriptor.sync") { |call| kind.get(call[0]).sync }
      definition.fallible("[method]descriptor.get-flags") { |call| codec.flags(kind.get(call[0]).flags) }
      definition.fallible("[method]descriptor.get-type") { |call| codec.type(kind.get(call[0]).type) }
      definition.fallible("[method]descriptor.stat") { |call| codec.stat(kind.get(call[0]).stat) }
      definition.fallible("[method]descriptor.metadata-hash") { |call| codec.hash(kind.get(call[0]).metadata_hash) }
      definition.func("[method]descriptor.is-same-object") { |call| kind.get(call[0]).same_object?(kind.get(call[1])) }
      definition.fallible("[method]descriptor.set-size") do |call|
        kind.get(call[0]).size = call.u64(1)
        nil
      end
      definition.fallible("[method]descriptor.set-times") do |call|
        kind.get(call[0]).set_times(codec.update(call[1]), codec.update(call[2]))
      end
    end

    private def beneath(definition, kind, codec) : Nil
      definition.fallible("[method]descriptor.create-directory-at") { |call| kind.get(call[0]).create_directory_at(call.string(1)) }
      definition.fallible("[method]descriptor.remove-directory-at") { |call| kind.get(call[0]).remove_directory_at(call.string(1)) }
      definition.fallible("[method]descriptor.unlink-file-at") { |call| kind.get(call[0]).unlink_file_at(call.string(1)) }
      definition.fallible("[method]descriptor.readlink-at") { |call| kind.get(call[0]).readlink_at(call.string(1)) }
      definition.fallible("[method]descriptor.symlink-at") { |call| kind.get(call[0]).symlink_at(call.string(1), call.string(2)) }
      definition.fallible("[method]descriptor.stat-at") { |call| codec.stat(kind.get(call[0]).stat_at(call.string(2), follow?(call))) }
      definition.fallible("[method]descriptor.metadata-hash-at") do |call|
        codec.hash(kind.get(call[0]).metadata_hash_at(call.string(2), follow?(call)))
      end
      definition.fallible("[method]descriptor.set-times-at") do |call|
        kind.get(call[0]).set_times_at(call.string(2), follow?(call), codec.update(call[3]), codec.update(call[4]))
      end
      definition.fallible("[method]descriptor.link-at") do |call|
        kind.get(call[0]).link_at(call.string(2), follow?(call), kind.get(call[3]), call.string(4))
      end
      definition.fallible("[method]descriptor.rename-at") do |call|
        kind.get(call[0]).rename_at(call.string(1), kind.get(call[2]), call.string(3))
      end
      definition.fallible("[method]descriptor.open-at") do |call|
        flags = codec.open_flags(call[3].as(Component::Values::Flags))
        access = codec.access(call[4].as(Component::Values::Flags))
        kind.own(call.host, kind.get(call[0]).open_at(call.string(2), follow?(call), flags, access))
      end
    end

    private def follow?(call : Call) : Bool
      call.flag?(1, "symlink-follow")
    end
  end
end
