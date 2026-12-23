require "../../../../../spec_helper"

describe Awsm::WASI::Preview2::Interfaces::Random::Random do
  describe ".get_random_bytes" do
    it "returns requested number of bytes" do
      bytes = Awsm::WASI::Preview2::Interfaces::Random::Random.get_random_bytes(16_u64)

      bytes.size.should eq(16)
    end

    it "returns different values on each call" do
      bytes1 = Awsm::WASI::Preview2::Interfaces::Random::Random.get_random_bytes(32_u64)
      bytes2 = Awsm::WASI::Preview2::Interfaces::Random::Random.get_random_bytes(32_u64)

      # Extremely unlikely to be the same
      bytes1.should_not eq(bytes2)
    end

    it "works with zero length" do
      bytes = Awsm::WASI::Preview2::Interfaces::Random::Random.get_random_bytes(0_u64)

      bytes.size.should eq(0)
    end

    it "returns non-zero bytes" do
      bytes = Awsm::WASI::Preview2::Interfaces::Random::Random.get_random_bytes(100_u64)

      # Should have at least some non-zero bytes (statistically)
      non_zero_count = bytes.count { |b| b != 0 }
      non_zero_count.should be > 50 # At least half should be non-zero
    end
  end

  describe ".get_random_u64" do
    it "returns a u64 value" do
      value = Awsm::WASI::Preview2::Interfaces::Random::Random.get_random_u64

      value.should be_a(UInt64)
    end

    it "returns different values on each call" do
      value1 = Awsm::WASI::Preview2::Interfaces::Random::Random.get_random_u64
      value2 = Awsm::WASI::Preview2::Interfaces::Random::Random.get_random_u64
      value3 = Awsm::WASI::Preview2::Interfaces::Random::Random.get_random_u64

      # All three should be different (statistically)
      ([value1, value2, value3].uniq.size).should eq(3)
    end

    it "uses full range" do
      # Generate several values and check we get high bits set sometimes
      values = Array.new(10) { Awsm::WASI::Preview2::Interfaces::Random::Random.get_random_u64 }

      # At least one should have high bit set (>= 2^63)
      values.any? { |v| v >= (1_u64 << 63) }.should be_true
    end
  end

  describe ".get_insecure_random_bytes" do
    it "returns requested number of bytes" do
      bytes = Awsm::WASI::Preview2::Interfaces::Random::Random.get_insecure_random_bytes(16_u64)

      bytes.size.should eq(16)
    end

    it "returns different values on each call" do
      bytes1 = Awsm::WASI::Preview2::Interfaces::Random::Random.get_insecure_random_bytes(32_u64)
      bytes2 = Awsm::WASI::Preview2::Interfaces::Random::Random.get_insecure_random_bytes(32_u64)

      # Should be different
      bytes1.should_not eq(bytes2)
    end

    it "works with zero length" do
      bytes = Awsm::WASI::Preview2::Interfaces::Random::Random.get_insecure_random_bytes(0_u64)

      bytes.size.should eq(0)
    end
  end

  describe ".get_insecure_random_u64" do
    it "returns a u64 value" do
      value = Awsm::WASI::Preview2::Interfaces::Random::Random.get_insecure_random_u64

      value.should be_a(UInt64)
    end

    it "returns different values on each call" do
      value1 = Awsm::WASI::Preview2::Interfaces::Random::Random.get_insecure_random_u64
      value2 = Awsm::WASI::Preview2::Interfaces::Random::Random.get_insecure_random_u64
      value3 = Awsm::WASI::Preview2::Interfaces::Random::Random.get_insecure_random_u64

      # All three should be different (statistically)
      ([value1, value2, value3].uniq.size).should eq(3)
    end
  end
end
