module Awsm::WASI::FS
  # Kind of filesystem object, as reported to guests.
  enum FileType
    Unknown
    BlockDevice
    CharacterDevice
    Directory
    Fifo
    SymbolicLink
    RegularFile
    Socket
  end

  # Attributes of a filesystem object. Timestamps a backend does not track are `nil`.
  record Metadata,
    type : FileType,
    size : UInt64,
    links : UInt64 = 1_u64,
    inode : UInt64 = 0_u64,
    device : UInt64 = 0_u64,
    accessed : Time? = nil,
    modified : Time? = nil,
    changed : Time? = nil

  # One entry of a directory listing. `.` and `..` are never included.
  record Entry, name : String, type : FileType, inode : UInt64

  # Special timestamp updates; a concrete update is given as a `Time`.
  enum TimeUpdate
    Keep
    Now
  end

  # How a file is opened. `create` makes a missing file, `exclusive` also
  # fails when the name already exists.
  record OpenOptions,
    read : Bool = true,
    write : Bool = false,
    create : Bool = false,
    exclusive : Bool = false,
    truncate : Bool = false
end
