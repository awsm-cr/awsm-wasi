require "../../../../../spec_helper"

describe Awsm::WASI::Preview2::Interfaces::Clocks::MonotonicClock do
  describe ".now" do
    it "returns a monotonic timestamp" do
      t1 = Awsm::WASI::Preview2::Interfaces::Clocks::MonotonicClock.now
      sleep 1.milliseconds
      t2 = Awsm::WASI::Preview2::Interfaces::Clocks::MonotonicClock.now

      t2.should be > t1
    end

    it "returns nanoseconds" do
      t = Awsm::WASI::Preview2::Interfaces::Clocks::MonotonicClock.now

      # Should be a reasonable value (not zero, not absurdly large)
      t.should be > 0_u64
      t.should be < UInt64::MAX
    end

    it "is monotonically increasing" do
      timestamps = [] of UInt64
      10.times do
        timestamps << Awsm::WASI::Preview2::Interfaces::Clocks::MonotonicClock.now
      end

      # Verify all timestamps are in ascending order (or equal for fast systems)
      timestamps.each_cons(2) do |(a, b)|
        b.should be >= a
      end
    end
  end

  describe ".resolution" do
    it "returns a resolution value" do
      resolution = Awsm::WASI::Preview2::Interfaces::Clocks::MonotonicClock.resolution

      # Should be a positive value
      resolution.should be > 0_u64

      # Should be reasonable (not more than 1 second)
      resolution.should be < 1_000_000_000_u64
    end
  end
end
