require "./input"
require "./output"

module Awsm::WASI::Streams
  # An input that belongs to something else, to which the block closes it.
  # :nodoc:
  class InputView < Input
    def initialize(@input : Input, &@on_close : ->)
    end

    def ready? : Bool
      @input.ready?
    end

    def signal : Signal?
      @input.signal
    end

    def try_read(slice : Bytes) : Int32?
      @input.try_read(slice)
    end

    def close : Nil
      @on_close.call
    end
  end

  # An output that belongs to something else, to which the block closes it.
  # :nodoc:
  class OutputView < Output
    def initialize(@output : Output, &@on_close : ->)
    end

    def ready? : Bool
      @output.ready?
    end

    def signal : Signal?
      @output.signal
    end

    def room : UInt64
      @output.room
    end

    def write(bytes : Bytes) : Nil
      @output.write(bytes)
    end

    def flush : Nil
      @output.flush
    end

    def close : Nil
      @on_close.call
    end
  end
end
