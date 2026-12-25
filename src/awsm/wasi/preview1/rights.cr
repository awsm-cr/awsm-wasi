module Awsm::WASI::Preview1
  # The `rights` flags of `wasi_snapshot_preview1`, in ABI order.
  @[Flags]
  enum Rights : UInt64
    FdDatasync
    FdRead
    FdSeek
    FdFdstatSetFlags
    FdSync
    FdTell
    FdWrite
    FdAdvise
    FdAllocate
    PathCreateDirectory
    PathCreateFile
    PathLinkSource
    PathLinkTarget
    PathOpen
    FdReaddir
    PathReadlink
    PathRenameSource
    PathRenameTarget
    PathFilestatGet
    PathFilestatSetSize
    PathFilestatSetTimes
    FdFilestatGet
    FdFilestatSetSize
    FdFilestatSetTimes
    PathSymlink
    PathRemoveDirectory
    PathUnlinkFile
    PollFdReadwrite
    SockShutdown
    SockAccept

    # Rights meaningful on a regular file.
    FILE = FdDatasync | FdRead | FdSeek | FdFdstatSetFlags | FdSync | FdTell | FdWrite |
      FdAdvise | FdAllocate | FdFilestatGet | FdFilestatSetSize | FdFilestatSetTimes |
      PollFdReadwrite

    # Rights meaningful on a directory.
    DIRECTORY = FdDatasync | FdFdstatSetFlags | FdSync | FdReaddir | FdFilestatGet | FdFilestatSetTimes |
      PathCreateDirectory | PathCreateFile | PathLinkSource | PathLinkTarget | PathOpen |
      PathReadlink | PathRenameSource | PathRenameTarget | PathFilestatGet |
      PathFilestatSetSize | PathFilestatSetTimes | PathSymlink | PathRemoveDirectory |
      PathUnlinkFile | PollFdReadwrite

    # Everything that changes the filesystem; withheld from read-only preopens.
    MUTATING = FdWrite | FdAllocate | FdFilestatSetSize | FdFilestatSetTimes |
      PathCreateDirectory | PathCreateFile | PathLinkSource | PathLinkTarget |
      PathRenameSource | PathRenameTarget | PathFilestatSetSize |
      PathFilestatSetTimes | PathSymlink | PathRemoveDirectory | PathUnlinkFile

    INPUT_STREAM  = FdRead | FdFdstatSetFlags | FdFilestatGet | PollFdReadwrite
    OUTPUT_STREAM = FdWrite | FdFdstatSetFlags | FdFilestatGet | PollFdReadwrite
    LISTENER      = FdFdstatSetFlags | FdFilestatGet | PollFdReadwrite | SockAccept
    CONNECTION    = INPUT_STREAM | OUTPUT_STREAM | SockShutdown

    # What reading and writing a file needs it to be opened for.
    READING = FdRead
    WRITING = FdWrite | FdAllocate | FdFilestatSetSize

    # Whether every right in *other* is present.
    def covers?(other : Rights) : Bool
      (other.value & ~value) == 0
    end

    # The error for lacking these rights. Like in POSIX, a file that was not
    # opened for reading or writing is a bad descriptor for it.
    def errno : Errno
      case self
      when .fd_read?, .fd_write?  then Errno::BadDescriptor
      when .intersects?(MUTATING) then Errno::NotPermitted
      else                             Errno::NotCapable
      end
    end

    # :nodoc:
    def intersects?(other : Rights) : Bool
      (value & other.value) != 0
    end
  end
end
