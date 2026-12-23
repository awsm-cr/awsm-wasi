require "../../../../../spec_helper"

describe Awsm::WASI::Preview2::Interfaces::Clocks::WallClock do
  describe "Datetime" do
    it "creates from time" do
      time = Time.utc(2024, 1, 1, 12, 0, 0)
      datetime = Awsm::WASI::Preview2::Interfaces::Clocks::WallClock::Datetime.from_time(time)

      datetime.seconds.should eq(time.to_unix.to_u64)
      datetime.nanoseconds.should eq(0)
    end

    it "converts to time" do
      datetime = Awsm::WASI::Preview2::Interfaces::Clocks::WallClock::Datetime.new(
        1704110400_u64, # 2024-01-01 12:00:00 UTC
        123456789_u32
      )

      time = datetime.to_time
      time.to_unix.should eq(1704110400)
      time.nanosecond.should eq(123456789)
    end

    it "roundtrips time conversion" do
      original = Time.utc(2024, 6, 15, 10, 30, 45, nanosecond: 987654321)
      datetime = Awsm::WASI::Preview2::Interfaces::Clocks::WallClock::Datetime.from_time(original)
      restored = datetime.to_time

      restored.to_unix.should eq(original.to_unix)
      restored.nanosecond.should eq(original.nanosecond)
    end
  end

  describe ".now" do
    it "returns current time" do
      before = Time.utc
      datetime = Awsm::WASI::Preview2::Interfaces::Clocks::WallClock.now
      after = Time.utc

      # Datetime should be between before and after
      datetime.seconds.should be >= before.to_unix.to_u64
      datetime.seconds.should be <= after.to_unix.to_u64
    end

    it "returns reasonable values" do
      datetime = Awsm::WASI::Preview2::Interfaces::Clocks::WallClock.now

      # Should be after year 2020 (1577836800) and before year 2100 (4102444800)
      datetime.seconds.should be > 1577836800_u64
      datetime.seconds.should be < 4102444800_u64

      # Nanoseconds should be less than 1 second
      datetime.nanoseconds.should be < 1_000_000_000_u32
    end
  end

  describe ".resolution" do
    it "returns a resolution value" do
      resolution = Awsm::WASI::Preview2::Interfaces::Clocks::WallClock.resolution

      resolution.seconds.should eq(0)
      resolution.nanoseconds.should be > 0_u32
      resolution.nanoseconds.should be < 1_000_000_000_u32
    end
  end
end
