require "./poll"

module Awsm::WASI
  # Becomes ready once and stays so.
  # :nodoc:
  class Latch < Pollable
    getter signal : Signal = Signal.new
    @open = Atomic(Bool).new(false)

    def open : Nil
      @open.set(true)
      signal.notify
    end

    def ready? : Bool
      @open.get
    end
  end
end
