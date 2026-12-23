# Common types shared between WASI Preview 1 and Preview 2
#
# These types provide a consistent interface across different WASI versions,
# enabling code reuse and simplifying migration between versions.
module Awsm::WASI
  # Stream error enumeration
  #
  # Represents errors that can occur during I/O stream operations.
  # Shared between Preview 1 and Preview 2 implementations.
  #
  # ## Values
  # - `LastOperationFailed`: The last I/O operation failed (e.g., network error, disk full)
  # - `Closed`: The stream has been closed and cannot be used
  enum StreamError
    LastOperationFailed
    Closed
  end

  # Result type for fallible operations
  #
  # A Rust-inspired result type that represents either success (`ok`) or failure (`err`).
  # This provides a type-safe way to handle errors without exceptions.
  #
  # Shared between Preview 1 and Preview 2 implementations.
  #
  # ## Usage
  #
  # ```
  # # Create a successful result
  # result = WASI::Result(Int32, String).ok(42)
  #
  # # Create an error result
  # result = WASI::Result(Int32, String).err("something went wrong")
  #
  # # Check result and unwrap
  # if result.ok?
  #   value = result.unwrap
  # else
  #   error = result.unwrap_err
  # end
  #
  # # Transform values with map
  # result.map { |x| x * 2 }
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
    # result = WASI::Result(Int32, String).ok(42)
    # result.ok? # => true
    # ```
    def self.ok(value : T)
      new(:ok, value, nil)
    end

    # Create an error result containing an error value
    #
    # ```
    # result = WASI::Result(Int32, String).err("failed")
    # result.err? # => true
    # ```
    def self.err(error : E)
      new(:err, nil, error)
    end

    # Check if the result is successful
    #
    # ```
    # WASI::Result(Int32, String).ok(42).ok? # => true
    # ```
    def ok?
      @tag == :ok
    end

    # Check if the result is an error
    #
    # ```
    # WASI::Result(Int32, String).err("fail").err? # => true
    # ```
    def err?
      @tag == :err
    end

    # Extract the success value, raising if the result is an error
    #
    # ```
    # WASI::Result(Int32, String).ok(42).unwrap      # => 42
    # WASI::Result(Int32, String).err("fail").unwrap # raises
    # ```
    def unwrap : T
      raise "Called unwrap on an error result" if err?
      @ok_value.not_nil!
    end

    # Extract the error value, raising if the result is successful
    #
    # ```
    # WASI::Result(Int32, String).err("fail").unwrap_err # => "fail"
    # WASI::Result(Int32, String).ok(42).unwrap_err      # raises
    # ```
    def unwrap_err : E
      raise "Called unwrap_err on an ok result" if ok?
      @err_value.not_nil!
    end

    # Transform the success value using a block
    #
    # If the result is an error, returns the error unchanged.
    #
    # ```
    # WASI::Result(Int32, String).ok(21).map { |x| x * 2 }      # => Result.ok(42)
    # WASI::Result(Int32, String).err("fail").map { |x| x * 2 } # => Result.err("fail")
    # ```
    def map(&block : T -> U) : Result(U, E) forall U
      if ok?
        Result(U, E).ok(yield unwrap)
      else
        Result(U, E).err(unwrap_err)
      end
    end

    # Transform the error value using a block
    #
    # If the result is successful, returns the value unchanged.
    #
    # ```
    # WASI::Result(Int32, String).err("fail").map_err { |e| e.upcase } # => Result.err("FAIL")
    # WASI::Result(Int32, String).ok(42).map_err { |e| e.upcase }      # => Result.ok(42)
    # ```
    def map_err(&block : E -> F) : Result(T, F) forall F
      if ok?
        Result(T, F).ok(unwrap)
      else
        Result(T, F).err(yield unwrap_err)
      end
    end
  end
end
