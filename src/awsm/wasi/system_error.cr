module Awsm::WASI
  # Host-independent failure codes shared by the filesystem, stream and socket
  # layers. Each WASI version maps these onto its own error enumeration.
  enum ErrorCode
    Access
    AddressInUse
    AddressNotAvailable
    Again
    AlreadyConnected
    BadDescriptor
    Busy
    ConnectionAborted
    ConnectionRefused
    ConnectionReset
    CrossDevice
    Deadlock
    DiskQuota
    Exist
    FileTooLarge
    HostUnreachable
    IllegalByteSequence
    Interrupted
    Invalid
    InvalidSeek
    InvalidState
    Io
    IsDirectory
    Loop
    MessageSize
    NameTooLong
    NetworkUnreachable
    NoDevice
    NoEntry
    NoMemory
    NoOperation
    NoSpace
    NotConnected
    NotDirectory
    NotEmpty
    NotPermitted
    NotSocket
    Overflow
    Pipe
    ReadOnly
    TextFileBusy
    TimedOut
    TooManyFiles
    TooManyLinks
    Unsupported
  end

  # Raised by host-side WASI operations. Linkers translate it into the error
  # value of the calling WASI version, so it never reaches the guest as a trap.
  class SystemError < Error::Base
    getter code : ErrorCode

    def initialize(@code : ErrorCode, message : String = code.to_s, cause : Exception? = nil)
      super(message, cause)
    end

    # Builds the error for the calling thread's current `errno`.
    def self.from_errno(errno : Errno = Errno.value) : SystemError
      new(code_for(errno), errno.message)
    end

    # Converts an exception raised by the Crystal standard library, vfs or
    # vsock. Unknown failures become `ErrorCode::Io`.
    def self.wrap(ex : Exception) : SystemError
      return ex if ex.is_a?(SystemError)
      new(code_of(ex), ex.message || ex.class.name, ex)
    end

    # Runs the block, converting what the libraries raise with `.wrap`.
    def self.translate(&)
      yield
    rescue ex : SystemError
      raise ex
    rescue ex : ::IO::Error | ::VFS::ReadOnlyError | ::VSock::Middleware::ConnectionDenied | ::NotImplementedError | ArgumentError | OverflowError
      raise wrap(ex)
    end

    private def self.code_of(ex : Exception) : ErrorCode
      case ex
      when ::VFS::ReadOnlyError                  then ErrorCode::ReadOnly
      when ::VSock::Middleware::ConnectionDenied then ErrorCode::Access
      when OverflowError                         then ErrorCode::Overflow
      when ::NotImplementedError                 then ErrorCode::Unsupported
      when ArgumentError                         then ErrorCode::Invalid
      when ::IO::TimeoutError                    then ErrorCode::TimedOut
      when File::NotFoundError                   then ErrorCode::NoEntry
      when File::AccessDeniedError               then ErrorCode::Access
      when File::AlreadyExistsError              then ErrorCode::Exist
      when ::Socket::ConnectError                then from_os_error(ex) || ErrorCode::ConnectionRefused
      when ::Socket::BindError                   then from_os_error(ex) || ErrorCode::AddressInUse
      when ::IO::Error                           then from_os_error(ex) || from_memory_network(ex) || ErrorCode::Io
      else                                            ErrorCode::Io
      end
    end

    # vsock's in-memory network refuses connections with a plain `IO::Error`
    # that only its message tells apart.
    private def self.from_memory_network(ex : ::IO::Error) : ErrorCode?
      ErrorCode::ConnectionRefused if ex.message.try(&.starts_with?("Connection refused"))
    end

    private def self.from_os_error(ex : ::IO::Error) : ErrorCode?
      code = ex.os_error
      code.is_a?(Errno) ? code_for(code) : nil
    end

    # :nodoc:
    def self.code_for(errno : Errno) : ErrorCode
      case errno
      when .eacces?                  then ErrorCode::Access
      when .eaddrinuse?              then ErrorCode::AddressInUse
      when .eaddrnotavail?           then ErrorCode::AddressNotAvailable
      when .eagain?, .ewouldblock?   then ErrorCode::Again
      when .eisconn?                 then ErrorCode::AlreadyConnected
      when .ebadf?                   then ErrorCode::BadDescriptor
      when .ebusy?                   then ErrorCode::Busy
      when .econnaborted?            then ErrorCode::ConnectionAborted
      when .econnrefused?            then ErrorCode::ConnectionRefused
      when .econnreset?              then ErrorCode::ConnectionReset
      when .exdev?                   then ErrorCode::CrossDevice
      when .edeadlk?                 then ErrorCode::Deadlock
      when .edquot?                  then ErrorCode::DiskQuota
      when .eexist?                  then ErrorCode::Exist
      when .efbig?                   then ErrorCode::FileTooLarge
      when .ehostunreach?            then ErrorCode::HostUnreachable
      when .eilseq?                  then ErrorCode::IllegalByteSequence
      when .eintr?                   then ErrorCode::Interrupted
      when .einval?                  then ErrorCode::Invalid
      when .espipe?                  then ErrorCode::InvalidSeek
      when .eisdir?                  then ErrorCode::IsDirectory
      when .eloop?                   then ErrorCode::Loop
      when .emsgsize?                then ErrorCode::MessageSize
      when .enametoolong?            then ErrorCode::NameTooLong
      when .enetunreach?, .enetdown? then ErrorCode::NetworkUnreachable
      when .enodev?, .enxio?         then ErrorCode::NoDevice
      when .enoent?                  then ErrorCode::NoEntry
      when .enomem?, .enobufs?       then ErrorCode::NoMemory
      when .enospc?                  then ErrorCode::NoSpace
      when .enotconn?                then ErrorCode::NotConnected
      when .enotdir?                 then ErrorCode::NotDirectory
      when .enotempty?               then ErrorCode::NotEmpty
      when .eperm?                   then ErrorCode::NotPermitted
      when .enotsock?                then ErrorCode::NotSocket
      when .eoverflow?               then ErrorCode::Overflow
      when .epipe?                   then ErrorCode::Pipe
      when .erofs?                   then ErrorCode::ReadOnly
      when .etxtbsy?                 then ErrorCode::TextFileBusy
      when .etimedout?               then ErrorCode::TimedOut
      when .emfile?, .enfile?        then ErrorCode::TooManyFiles
      when .emlink?                  then ErrorCode::TooManyLinks
      when .enosys?, .eopnotsupp?    then ErrorCode::Unsupported
      else
        # macOS numbers ENOTSUP apart from EOPNOTSUPP, and `Errno` lacks it.
        errno.value == LibC::ENOTSUP ? ErrorCode::Unsupported : ErrorCode::Io
      end
    end
  end
end
