# WASI Preview 2: wasi:clocks/wall-clock@0.2.0
# Provides access to a wall clock for getting the current time

# WASI Preview 2 (`wasi:*@0.2.0`) namespace.
module Awsm::WASI::Preview2
  # WASI Preview 2 interface implementations (`wasi:*@0.2.0`).
  module Interfaces
    # WASI Preview 2 clock interfaces (`wasi:clocks/*@0.2.0`).
    module Clocks
      # Implementation of `wasi:clocks/wall-clock@0.2.0`.
      #
      # Represents a POSIX-style wall clock returning UTC timestamps as
      # `Datetime` records (`seconds` + `nanoseconds` since Unix epoch).
      #
      # ```
      # dt = Awsm::WASI::Preview2::Interfaces::Clocks::WallClock.now
      # dt.to_time # => Time (UTC)
      # ```
      module WallClock
        # A wall-clock timestamp in Unix `seconds` plus sub-second `nanoseconds`.
        #
        # Maps to `wasi:clocks/wall-clock@0.2.0#datetime`.
        #
        # ```
        # dt = Awsm::WASI::Preview2::Interfaces::Clocks::WallClock::Datetime.from_time(Time.utc)
        # dt.seconds
        # ```
        struct Datetime
          property seconds : UInt64
          property nanoseconds : UInt32

          # Creates a `Datetime` from Unix `seconds` and sub-second `nanoseconds`.
          #
          # - `seconds`: Whole seconds since `1970-01-01T00:00:00Z`.
          # - `nanoseconds`: Nanosecond offset within the second (`0..999_999_999`).
          def initialize(@seconds : UInt64, @nanoseconds : UInt32)
          end

          # Creates a `Datetime` from a Crystal `Time` instance.
          #
          # - `time`: Source `Time` value.
          def self.from_time(time : Time) : Datetime
            unix_seconds = time.to_unix.to_u64
            # Get nanoseconds component (0-999,999,999)
            nanoseconds = time.nanosecond.to_u32
            new(unix_seconds, nanoseconds)
          end

          # Converts this `Datetime` to a UTC Crystal `Time`.
          def to_time : Time
            Time.unix(@seconds.to_i64) + Time::Span.new(nanoseconds: @nanoseconds.to_i64)
          end
        end

        # Returns the current UTC wall-clock time as a `Datetime`.
        #
        # Maps to `wasi:clocks/wall-clock@0.2.0#now`.
        def self.now : Datetime
          Datetime.from_time(Time.utc)
        end

        # Returns the practical resolution of the wall clock as a `Datetime`.
        #
        # Maps to `wasi:clocks/wall-clock@0.2.0#resolution`.
        def self.resolution : Datetime
          # Most systems have nanosecond resolution
          # but practical resolution is typically microsecond (1000 ns)
          Datetime.new(0_u64, 1000_u32)
        end
      end
    end
  end
end
