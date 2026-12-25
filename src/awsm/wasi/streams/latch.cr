require "./poll"

module Awsm::WASI
  # :nodoc:
  # Becomes ready once and stays so.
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
