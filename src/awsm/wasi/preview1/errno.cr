require "../system_error"

module Awsm::WASI::Preview1
  # The `errno` enumeration of `wasi_snapshot_preview1`, in ABI order.
  enum Errno : UInt16
    Success
    TooBig
    Access
    AddressInUse
    AddressNotAvailable
    AddressFamilyNotSupported
    Again
    Already
    BadDescriptor
    BadMessage
    Busy
    Canceled
    Child
    ConnectionAborted
    ConnectionRefused
    ConnectionReset
    Deadlock
    DestinationRequired
    Domain
    DiskQuota
    Exist
    Fault
    FileTooLarge
    HostUnreachable
    IdentifierRemoved
    IllegalByteSequence
    InProgress
    Interrupted
    Invalid
    Io
    IsConnected
    IsDirectory
    Loop
    TooManyFiles
    TooManyLinks
    MessageSize
    Multihop
    NameTooLong
    NetworkDown
    NetworkReset
    NetworkUnreachable
    TooManyFilesInSystem
    NoBuffers
    NoDevice
    NoEntry
    NoExec
    NoLock
    NoLink
    NoMemory
    NoMessage
    NoProtocolOption
    NoSpace
    NotImplemented
    NotConnected
    NotDirectory
    NotEmpty
    NotRecoverable
    NotSocket
    Unsupported
    NoTty
    NoSuchDevice
    Overflow
    OwnerDead
    NotPermitted
    Pipe
    Protocol
    ProtocolNotSupported
    PrototypeMismatch
    Range
    ReadOnly
    InvalidSeek
    NoProcess
    Stale
    TimedOut
    TextFileBusy
    CrossDevice
    NotCapable

    # The value reporting a host-side failure to the guest.
    def self.from(code : ErrorCode) : Errno
      case code
      in .access?                then Access
      in .address_in_use?        then AddressInUse
      in .address_not_available? then AddressNotAvailable
      in .again?                 then Again
      in .already_connected?     then IsConnected
      in .bad_descriptor?        then BadDescriptor
      in .busy?                  then Busy
      in .connection_aborted?    then ConnectionAborted
      in .connection_refused?    then ConnectionRefused
      in .connection_reset?      then ConnectionReset
      in .cross_device?          then CrossDevice
      in .deadlock?              then Deadlock
      in .disk_quota?            then DiskQuota
      in .exist?                 then Exist
      in .file_too_large?        then FileTooLarge
      in .host_unreachable?      then HostUnreachable
      in .illegal_byte_sequence? then IllegalByteSequence
      in .interrupted?           then Interrupted
      in .invalid?               then Invalid
      in .invalid_seek?          then InvalidSeek
      in .invalid_state?         then Invalid
      in .io?                    then Io
      in .is_directory?          then IsDirectory
      in .loop?                  then Loop
      in .message_size?          then MessageSize
      in .name_too_long?         then NameTooLong
      in .network_unreachable?   then NetworkUnreachable
      in .no_device?             then NoDevice
      in .no_entry?              then NoEntry
      in .no_memory?             then NoMemory
      in .no_operation?          then Invalid
      in .no_space?              then NoSpace
      in .not_connected?         then NotConnected
      in .not_directory?         then NotDirectory
      in .not_empty?             then NotEmpty
      in .not_permitted?         then NotPermitted
      in .not_socket?            then NotSocket
      in .overflow?              then Overflow
      in .pipe?                  then Pipe
      in .read_only?             then ReadOnly
      in .text_file_busy?        then TextFileBusy
      in .timed_out?             then TimedOut
      in .too_many_files?        then TooManyFiles
      in .too_many_links?        then TooManyLinks
      in .unsupported?           then Unsupported
      end
    end
  end
end
