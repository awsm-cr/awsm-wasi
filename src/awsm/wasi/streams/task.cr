require "./poll"
require "../system_error"

module Awsm::WASI
  # The result of work done on another fiber, ready once that is finished.
  class Task(T) < Pollable
    getter signal : Signal = Signal.new

    def initialize(&work : -> T)
      @lock = Sync::RWLock.new
      @outcome = nil.as(Outcome(T) | Exception | Nil)
      spawn(name: "awsm-wasi-task") do
        outcome = begin
          Outcome(T).new(SystemError.translate { work.call })
        rescue ex
          ex
        end
        @lock.write { @outcome = outcome }
        signal.notify
      end
    end

    private record Outcome(T), value : T

    def ready? : Bool
      @lock.read { !@outcome.nil? }
    end

    # Waits for the result. Raises what the work raised.
    def result : T
      block
      case outcome = @lock.read { @outcome }
      when Exception then raise outcome
      else                outcome.as(Outcome(T)).value
      end
    end
  end
end
