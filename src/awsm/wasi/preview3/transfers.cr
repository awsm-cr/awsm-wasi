require "../bindings/definition"
require "../streams/latch"
require "../streams/output"

module Awsm::WASI
  # :nodoc:
  # Moves data between the streams of a guest and those of the host.
  #
  # Each transfer runs on a fiber of its own until the data ends, the other side
  # goes away or something fails, and reports that through a
  # `future<result<_, error-code>>`. The data of the host is only fetched when
  # the guest asks for it.
  class Transfers
    private alias Value = Component::Value
    private alias V = Component::V

    # *error_type* is the `error-code` of the interface, to which the block
    # converts failures.
    def initialize(error_type : Component::Types::ValueType, &@error : SystemError -> Value)
      @result_type = Component::Types::ResultType.new(nil, error_type)
    end

    # Hands an input to the guest, as a tuple of a `stream<u8>` and the future.
    # The input is closed after use. A failure of the block fails the transfer.
    def bytes(call : Bindings::Call, &open : -> Streams::Input) : Value
      with_outcome(call, Component::Types::U8, open) do |input, writer|
        buffer = Bytes.new(Streams::CHUNK)
        abandoned = Latch.new
        writer.on_reader_gone { abandoned.open }
        Transfers.supply(writer, input, abandoned) do
          count = input.try_read(buffer)
          next true if count.nil?
          count > 0 && writer.write(buffer[0, count])
        end
      end
    end

    # Elements handed over at once by `#listing`.
    private BATCH = 64

    # Hands the entries of a directory to the guest, as a tuple of a
    # `stream<element>` and the future. The block makes an *element* of an entry. A
    # failure of *open* fails the transfer.
    def listing(call : Bindings::Call, element : Component::Types::ValueType, open : -> FS::Listing, &encode : FS::Entry -> Value) : Value
      with_outcome(call, element, open) do |listing, writer|
        until (batch = listing.take(BATCH)).empty?
          break unless writer.write(batch.map(&encode))
        end
      end
    end

    # Sends a `stream<u8>` of the guest to an output, which is closed afterwards.
    # Returns the future. A failure of the block fails the transfer.
    def consume(call : Bindings::Call, reader : Component::StreamReader, &open : -> Streams::Output) : Value
      outcome, future = call.store.future(@result_type)
      output = attempt(open)
      call.host.transfer(call.store) do
        failure = output.as?(SystemError)
        begin
          deliver(reader, output) if output.is_a?(Streams::Output)
        rescue ex : SystemError
          failure = ex
        ensure
          reader.close
        end
        report(outcome, failure)
      end
      future
    end

    # Passes on what the block takes from *source*, while the guest wants more
    # and the block returns true. The block is called when *source* is ready.
    # Ends once *abandoned* is open, which must happen when the reader is gone.
    def self.supply(writer : Component::StreamWriter, source : Pollable, abandoned : Latch, & : -> Bool) : Nil
      while writer.wait_for_reader
        Pollable.wait([source, abandoned] of Pollable)
        break if abandoned.ready? || !yield
      end
    end

    private def deliver(reader : Component::StreamReader, output : Streams::Output) : Nil
      while bytes = reader.read_bytes(Streams::CHUNK)
        output.write_all(bytes)
      end
      output.deliver
    ensure
      output.close
    end

    private def with_outcome(call : Bindings::Call, element : Component::Types::ValueType, open : -> T, &body : T, Component::StreamWriter -> _) : Value forall T
      writer, reader = call.store.stream(element)
      outcome, future = call.store.future(@result_type)
      source = attempt(open)
      call.host.transfer(call.store) do
        failure = source.as?(SystemError)
        begin
          body.call(source, writer) if source.is_a?(T)
        rescue ex : SystemError
          failure = ex
        ensure
          source.close if source.is_a?(T) && source.responds_to?(:close)
          writer.close
        end
        report(outcome, failure)
      end
      V.tuple(reader, future)
    end

    private def attempt(open : -> T) : T | SystemError forall T
      SystemError.translate { open.call }
    rescue ex : SystemError
      ex
    end

    private def report(outcome : Component::FutureWriter, failure : SystemError?) : Nil
      outcome.write(failure ? V.error(@error.call(failure)) : V.ok)
    ensure
      outcome.close
    end
  end
end
