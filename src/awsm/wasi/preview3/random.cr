require "random/secure"

# WASI Preview 3 (`wasi:*@0.3.0`) fiber-native async component model implementation.
module Awsm::WASI::Preview3
  # WASI 0.3 Random interfaces:
  # - `wasi:random/random@0.3.0`
  # - `wasi:random/insecure@0.3.0`
  # - `wasi:random/insecure-seed@0.3.0`
  #
  # ```
  # bytes = Awsm::WASI::Preview3::Random.get_random_bytes(32_u64)
  # seed_hi, seed_lo = Awsm::WASI::Preview3::Random.insecure_seed
  # ```
  module Random
    # Returns `len` cryptographically secure random bytes.
    #
    # Maps to `wasi:random/random@0.3.0#get-random-bytes`.
    #
    # - `len`: Number of random bytes to generate.
    def self.get_random_bytes(len : UInt64) : Bytes
      bytes = Bytes.new(len.to_i32)
      ::Random::Secure.random_bytes(bytes) if len > 0
      bytes
    end

    # Returns a cryptographically secure random `UInt64`.
    #
    # Maps to `wasi:random/random@0.3.0#get-random-u64`.
    def self.get_random_u64 : UInt64
      ::Random::Secure.rand(UInt64)
    end

    # Returns `len` non-cryptographic pseudo-random bytes.
    #
    # Maps to `wasi:random/insecure@0.3.0#get-insecure-random-bytes`.
    #
    # - `len`: Number of bytes to generate.
    def self.get_insecure_random_bytes(len : UInt64) : Bytes
      bytes = Bytes.new(len.to_i32)
      ::Random::DEFAULT.random_bytes(bytes) if len > 0
      bytes
    end

    # Returns a non-cryptographic pseudo-random `UInt64`.
    #
    # Maps to `wasi:random/insecure@0.3.0#get-insecure-random-u64`.
    def self.get_insecure_random_u64 : UInt64
      ::Random::DEFAULT.rand(UInt64)
    end

    # Returns a 128-bit seed tuple `{UInt64, UInt64}` for initializing PRNGs.
    #
    # Maps to `wasi:random/insecure-seed@0.3.0#insecure-seed`.
    def self.insecure_seed : {UInt64, UInt64}
      {::Random::Secure.rand(UInt64), ::Random::Secure.rand(UInt64)}
    end
  end
end
