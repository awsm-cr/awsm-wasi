require "sync/rw_lock"

module Awsm::WASI
  # :nodoc:
  # An object with several users, such as a file and the streams that were made
  # from it. It is disposed of when the last of them closes it.
  module Shared
    @users = Atomic(Int32).new(1)

    # Adds a user, who must call `#close` too.
    def retain : self
      @users.add(1)
      self
    end

    # Ends one use. Call it exactly once per user.
    def close : Nil
      dispose if @users.sub(1) == 1
    end

    # Releases what the object holds, whoever else is using it.
    abstract def dispose : Nil
  end
end
