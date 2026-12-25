require "../system_error"
require "./errno"

module Awsm::WASI::Preview1
  # :nodoc:
  # Ends the current call with a specific errno.
  class CallError < Error::Base
    getter errno : Errno

    def initialize(@errno : Errno)
      super(@errno.to_s)
    end
  end

  # :nodoc:
  # Little-endian access to the calling guest's linear memory. Any pointer
  # outside it ends the call with `Errno::Fault`.
  struct GuestMemory
    # Bytes moved by a single read or write call; guests must handle short counts.
    MAX_TRANSFER = 1 << 20

    # Vector length limit, as on Linux.
    MAX_VECTORS = 1024

    def initialize(@memory : Runtime::Memory)
    end

    # Raises unless the whole range lies in memory.
    def check(address : UInt32, length : Int) : Nil
      raise CallError.new(Errno::Fault) if address.to_u64 + length.to_u64 > @memory.byte_size
    end

    # Copies *length* bytes out. The bounds check comes first, so the
    # allocation never exceeds the guest's own memory size.
    def bytes(address : UInt32, length : UInt32) : Bytes
      check(address, length)
      raise CallError.new(Errno::Overflow) if length > Int32::MAX
      pay(length)
      buffer = Bytes.new(length.to_i32)
      @memory.read(address, buffer)
      buffer
    end

    def write(address : UInt32, bytes : Bytes) : Nil
      check(address, bytes.size)
      pay(bytes.size)
      @memory.write(address, bytes)
    end

    def string(address : UInt32, length : UInt32) : String
      # Nothing longer is a valid path, and it must not be copied to find out.
      raise CallError.new(Errno::NameTooLong) if length > FS::PathResolver::MAX_PATH_BYTES
      String.new(bytes(address, length))
    end

    {% for type in [UInt8, UInt16, UInt32, UInt64] %}
      def read(type : {{type}}.class, address : UInt32) : {{type}}
        buffer = uninitialized UInt8[{{ {UInt8: 1, UInt16: 2, UInt32: 4, UInt64: 8}[type.stringify] }}]
        check(address, buffer.size)
        @memory.read(address, buffer.to_slice)
        ::IO::ByteFormat::LittleEndian.decode({{type}}, buffer.to_slice)
      end

      def write(address : UInt32, value : {{type}}) : Nil
        buffer = uninitialized UInt8[{{ {UInt8: 1, UInt16: 2, UInt32: 4, UInt64: 8}[type.stringify] }}]
        ::IO::ByteFormat::LittleEndian.encode(value, buffer.to_slice)
        write(address, buffer.to_slice)
      end
    {% end %}

    # Reads the `(pointer, length)` pairs of an iovec array and checks each,
    # keeping only as many as fit `MAX_TRANSFER`.
    def vectors(address : UInt32, count : UInt32) : Array({UInt32, UInt32})
      raise CallError.new(Errno::Invalid) if count > MAX_VECTORS
      check(address, count.to_u64 * 8)
      room = MAX_TRANSFER.to_u32
      vectors = [] of {UInt32, UInt32}
      count.times do |index|
        entry = address + index * 8
        pointer, length = read(UInt32, entry), read(UInt32, entry + 4)
        check(pointer, length)
        length = Math.min(length, room)
        next if length == 0
        room -= length
        vectors << {pointer, length}
      end
      vectors
    end

    # Concatenates the bytes an iovec array points at.
    def gather(address : UInt32, count : UInt32) : Bytes
      vectors = vectors(address, count)
      buffer = buffer(vectors)
      offset = 0
      vectors.each do |pointer, length|
        @memory.read(pointer, buffer[offset, length])
        offset += length.to_i32
      end
      buffer
    end

    # Yields a buffer as large as the iovec array to be filled, then copies the
    # number of bytes the block returns into the array. Returns that number.
    def scatter(address : UInt32, count : UInt32, & : Bytes -> Int32) : UInt32
      vectors = vectors(address, count)
      buffer = buffer(vectors)
      filled = yield buffer
      rest = buffer[0, filled]
      vectors.each do |pointer, length|
        part = rest[0, Math.min(rest.size, length)]
        break if part.empty?
        @memory.write(pointer, part)
        rest += part.size
      end
      filled.to_u32
    end

    private def buffer(vectors : Array({UInt32, UInt32})) : Bytes
      size = vectors.sum(0) { |_, length| length.to_i32 }
      pay(size)
      Bytes.new(size)
    end

    # Counts moving *size* bytes against the instructions the guest may execute.
    private def pay(size : Int) : Nil
      Runtime::Meter.current?.try(&.pay(size.to_u64 // Runtime::Activation::WorkUnit::Bytes.value))
    end
  end
end
