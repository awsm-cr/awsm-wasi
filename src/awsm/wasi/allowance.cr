module Awsm::WASI
  # :nodoc:
  # Bounds how much goes on for a guest that no resource of it stands for any
  # more, such as connections that still send what was written to them.
  class Allowance
    def initialize(@maximum : Int32)
      @used = Atomic(Int32).new(0)
    end

    # Takes one unit, which must be given back, unless all are taken.
    def take? : Bool
      return true if @used.add(1) < @maximum
      give
      false
    end

    def give : Nil
      @used.sub(1)
    end
  end
end
