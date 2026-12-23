# WASI Preview 2: wasi:clocks/wall-clock@0.2.0
# Provides access to a wall clock for getting the current time

module Awsm::WASI::Preview2
  module Interfaces
    module Clocks
      # Wall clock interface
      # Represents a POSIX-style wall clock
      module WallClock
        # A time and date in seconds plus nanoseconds
        struct Datetime
          property seconds : UInt64
          property nanoseconds : UInt32

          def initialize(@seconds : UInt64, @nanoseconds : UInt32)
          end

          # Create from Crystal Time
          def self.from_time(time : Time) : Datetime
            unix_seconds = time.to_unix.to_u64
            # Get nanoseconds component (0-999,999,999)
            nanoseconds = time.nanosecond.to_u32
            new(unix_seconds, nanoseconds)
          end

          # Convert to Crystal Time
          def to_time : Time
            Time.unix(@seconds.to_i64) + Time::Span.new(nanoseconds: @nanoseconds.to_i64)
          end
        end

        # Read the current value of the clock
        # Returns seconds since Unix epoch (1970-01-01 00:00:00 UTC)
        def self.now : Datetime
          Datetime.from_time(Time.utc)
        end

        # Query the resolution of the clock
        # Returns the smallest time interval that can be distinguished
        def self.resolution : Datetime
          # Most systems have nanosecond resolution
          # but practical resolution is typically microsecond (1000 ns)
          Datetime.new(0_u64, 1000_u32)
        end
      end
    end
  end
end
