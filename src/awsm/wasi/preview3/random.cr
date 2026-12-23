require "random/secure"

module Awsm::WASI::Preview3
  # WASI 0.3 Random interfaces:
  # - `wasi:random/random@0.3.0`
  # - `wasi:random/insecure@0.3.0`
  # - `wasi:random/insecure-seed@0.3.0`
  module Random
    def self.get_random_bytes(len : UInt64) : Bytes
      bytes = Bytes.new(len.to_i32)
      ::Random::Secure.random_bytes(bytes) if len > 0
      bytes
    end

    def self.get_random_u64 : UInt64
      ::Random::Secure.rand(UInt64)
    end

    def self.get_insecure_random_bytes(len : UInt64) : Bytes
      bytes = Bytes.new(len.to_i32)
      ::Random::DEFAULT.random_bytes(bytes) if len > 0
      bytes
    end

    def self.get_insecure_random_u64 : UInt64
      ::Random::DEFAULT.rand(UInt64)
    end

    def self.insecure_seed : {UInt64, UInt64}
      {::Random::Secure.rand(UInt64), ::Random::Secure.rand(UInt64)}
    end
  end
end
