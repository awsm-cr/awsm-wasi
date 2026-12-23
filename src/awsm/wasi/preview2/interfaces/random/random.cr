# WASI Preview 2: wasi:random/random@0.2.0
# Provides access to cryptographically secure random data

# WASI Preview 2 (`wasi:*@0.2.0`) namespace.
module Awsm::WASI::Preview2
  # WASI Preview 2 interface implementations (`wasi:*@0.2.0`).
  module Interfaces
    # WASI Preview 2 random interfaces (`wasi:random/*@0.2.0`).
    module Random
      # Implementation of `wasi:random/random@0.2.0` and `wasi:random/insecure@0.2.0`.
      #
      # Generates cryptographically secure random bytes/integers via `::Random::Secure`
      # as well as fast non-cryptographic random data for simulations.
      #
      # ```
      # token = Awsm::WASI::Preview2::Interfaces::Random::Random.get_random_bytes(16_u64)
      # val = Awsm::WASI::Preview2::Interfaces::Random::Random.get_random_u64
      # ```
      module Random
        # Get cryptographically secure random bytes
        # Returns a buffer filled with random data
        def self.get_random_bytes(len : UInt64) : Bytes
          bytes = Bytes.new(len)
          ::Random::Secure.random_bytes(bytes)
          bytes
        end

        # Get a single random u64 value
        # This is a convenience method that uses get_random_bytes
        def self.get_random_u64 : UInt64
          bytes = get_random_bytes(8_u64)
          bytes[0].to_u64 |
            (bytes[1].to_u64 << 8) |
            (bytes[2].to_u64 << 16) |
            (bytes[3].to_u64 << 24) |
            (bytes[4].to_u64 << 32) |
            (bytes[5].to_u64 << 40) |
            (bytes[6].to_u64 << 48) |
            (bytes[7].to_u64 << 56)
        end

        # Fill a buffer with insecure random data
        # This uses a faster PRNG that is not cryptographically secure
        # Suitable for non-security purposes like simulations
        def self.get_insecure_random_bytes(len : UInt64) : Bytes
          bytes = Bytes.new(len)
          len.times do |i|
            bytes[i] = ::Random.rand(256).to_u8
          end
          bytes
        end

        # Get a single insecure random u64 value
        def self.get_insecure_random_u64 : UInt64
          ::Random.rand(UInt64::MAX)
        end
      end
    end
  end
end
