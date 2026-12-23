# WASI Preview 1 (snapshot1) type definitions
#
# This module contains type definitions specific to WASI Preview 1, including
# error codes, file descriptors, and result types that match the WASI snapshot1
# specification.

module Awsm::WASI::Preview1
  # WASI error codes (errno values)
  #
  # These error codes match the POSIX errno values and are returned by
  # WASI functions to indicate various error conditions.
  #
  # ## Common Errors
  # - `Success`: No error occurred (0)
  # - `Access`: Permission denied
  # - `BadF`: Bad file descriptor
  # - `NoEnt`: No such file or directory
  # - `Io`: General I/O error
  #
  # See the WASI specification for the complete list of error codes.
  enum Errno : UInt16
    Success  =  0
    TooBig   =  1 # Argument list too long
    Access   =  2 # Permission denied
    Again    =  6 # Resource unavailable, try again
    BadF     =  8 # Bad file descriptor
    Busy     = 10 # Device or resource busy
    Exist    = 20 # File exists
    Inval    = 28 # Invalid argument
    Io       = 29 # I/O error
    IsDir    = 31 # Is a directory
    NoEnt    = 44 # No such file or directory
    NoSys    = 52 # Function not supported
    NotDir   = 54 # Not a directory
    NotEmpty = 55 # Directory not empty
    Perm     = 63 # Operation not permitted
  end

  # File descriptor handle type
  #
  # Represents an opaque handle to an open file, directory, or stream.
  # Valid file descriptors are non-negative integers.
  alias Fd = UInt32

  # Size type for byte counts and lengths
  #
  # Used for specifying buffer sizes, read/write lengths, etc.
  alias Size = UInt64

  # File size type
  #
  # Represents the size of a file in bytes.
  alias FileSize = UInt64

  # Timestamp type (nanoseconds since Unix epoch)
  #
  # WASI uses nanosecond-precision timestamps for file metadata
  # and clock operations. The value is the number of nanoseconds
  # since January 1, 1970 00:00:00 UTC.
  #
  # ```
  # now = Time.utc.to_unix_ns.to_u64
  # ```
  alias Timestamp = UInt64

  # Stream error enumeration
  #
  # Represents errors that can occur during stream I/O operations.
  # This is specific to Preview 1's stream handling.
  #
  # ## Values
  # - `LastOperationFailed`: The last I/O operation failed
  # - `Closed`: The stream has been closed
  enum StreamError
    LastOperationFailed
    Closed
  end

  # Result type for operations that can fail
  #
  # A Rust-inspired result type that represents either success (`ok`) or failure (`err`).
  # This is Preview 1's version of the common Result type, using Preview1::Errno
  # as the default error type.
  #
  # ## Usage
  #
  # ```
  # # Create a successful result
  # result = WASI::Preview1::Result(Int32, Errno).ok(42)
  #
  # # Create an error result
  # result = WASI::Preview1::Result(Int32, Errno).err(Errno::NoEnt)
  #
  # # Check result and unwrap
  # if result.ok?
  #   value = result.unwrap
  # else
  #   error = result.unwrap_err
  # end
  # ```
  struct Result(T, E)
    @tag : Symbol
    @ok_value : T?
    @err_value : E?

    private def initialize(@tag : Symbol, @ok_value : T?, @err_value : E?)
    end

    # Create a successful result containing a value
    #
    # ```
    # result = Result(Int32, Errno).ok(42)
    # result.ok? # => true
    # ```
    def self.ok(value : T)
      new(:ok, value, nil)
    end

    # Create an error result containing an error value
    #
    # ```
    # result = Result(Int32, Errno).err(Errno::NoEnt)
    # result.err? # => true
    # ```
    def self.err(error : E)
      new(:err, nil, error)
    end

    # Check if the result is successful
    #
    # ```
    # Result(Int32, Errno).ok(42).ok? # => true
    # ```
    def ok?
      @tag == :ok
    end

    # Check if the result is an error
    #
    # ```
    # Result(Int32, Errno).err(Errno::NoEnt).err? # => true
    # ```
    def err?
      @tag == :err
    end

    # Extract the success value, raising if the result is an error
    #
    # ```
    # Result(Int32, Errno).ok(42).unwrap            # => 42
    # Result(Int32, Errno).err(Errno::NoEnt).unwrap # raises
    # ```
    def unwrap : T
      if err?
        raise "Called unwrap on error result: #{@err_value}"
      end
      @ok_value.not_nil!
    end

    # Extract the error value, raising if the result is successful
    #
    # ```
    # Result(Int32, Errno).err(Errno::NoEnt).unwrap_err # => Errno::NoEnt
    # Result(Int32, Errno).ok(42).unwrap_err            # raises
    # ```
    def unwrap_err : E
      if ok?
        raise "Called unwrap_err on ok result"
      end
      @err_value.not_nil!
    end

    # Get the success value if ok, otherwise return nil
    #
    # ```
    # Result(Int32, Errno).ok(42).value            # => 42
    # Result(Int32, Errno).err(Errno::NoEnt).value # => nil
    # ```
    def value : T?
      @ok_value
    end

    # Get the error value if err, otherwise return nil
    #
    # ```
    # Result(Int32, Errno).err(Errno::NoEnt).error # => Errno::NoEnt
    # Result(Int32, Errno).ok(42).error            # => nil
    # ```
    def error : E?
      @err_value
    end
  end
end
