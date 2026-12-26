require "sync/rw_lock"
require "../system_error"
require "./types"

module Awsm::WASI::FS
  # :nodoc:
  # The directory listings that a guest has not finished reading. Bounds the memory
  # they take together.
  class Listings
    # About what an entry takes besides its name.
    private ENTRY_SIZE = 64

    def initialize(@maximum : UInt64)
      @used = 0_u64
      @lock = Sync::RWLock.new
    end

    # Keeps *entries* until the listing is closed. A single listing may take any
    # amount, so that every directory can be read.
    def open(entries : Array(Entry)) : Listing
      size = entries.sum(ENTRY_SIZE.to_u64) { |entry| (ENTRY_SIZE + entry.name.bytesize).to_u64 }
      @lock.write do
        if @used > 0 && @used + size > @maximum
          raise SystemError.new(ErrorCode::NoMemory, "the guest reads too many directories at once")
        end
        @used += size
      end
      Listing.new(self, entries, size)
    end

    protected def give_back(size : UInt64) : Nil
      @lock.write { @used -= size }
    end
  end

  # :nodoc:
  # What a directory contained at one time.
  class Listing
    getter entries : Array(Entry)

    def initialize(@listings : Listings, @entries, @size : UInt64)
      @position = 0
      @closed = Atomic(Bool).new(false)
    end

    # The next entries, at most *count*. Empty at the end.
    def take(count : Int32) : Array(Entry)
      @entries[@position, count].tap { |entries| @position += entries.size }
    end

    def close : Nil
      return if @closed.swap(true)
      @entries = [] of Entry
      @position = 0
      @listings.give_back(@size)
    end
  end
end
