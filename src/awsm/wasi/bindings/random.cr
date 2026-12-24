require "./definition"

module Awsm::WASI::Bindings
  # `wasi:random`, which only differs in names between versions.
  module RandomInterfaces
    extend self

    # Most bytes returned at once. 0.3 lets a host return fewer than asked; in 0.2
    # asking for more traps.
    MAX_BYTES = 1_u64 << 20

    def define(linker : Component::Linker, version : String, seed_function : String, exact : Bool) : Nil
      linker.interface("wasi:random/random@#{version}") do |interface|
        source(Definition.new(interface), "random", exact) { |config| config.secure_random }
      end
      linker.interface("wasi:random/insecure@#{version}") do |interface|
        source(Definition.new(interface), "insecure-random", exact) { |config| config.insecure_random }
      end
      linker.interface("wasi:random/insecure-seed@#{version}") do |interface|
        Definition.new(interface).func(seed_function) { |call| V.tuple(*call.host.insecure_seed) }
      end
    end

    private def source(definition : Definition, name : String, exact : Bool, &random : Config -> Random) : Nil
      definition.func("get-#{name}-bytes") do |call|
        length = call.u64(0)
        if length > MAX_BYTES
          raise SystemError.new(ErrorCode::NoMemory, "cannot return #{length} random bytes at once") if exact
          length = MAX_BYTES
        end
        random.call(call.host.config).random_bytes(length.to_i)
      end
      definition.func("get-#{name}-u64") { |call| random.call(call.host.config).rand(UInt64) }
    end
  end
end
