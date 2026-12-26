require "../config"
require "../streams/latch"
require "./socket_descriptor"

module Awsm::WASI::Preview1
  # The state of one preview1 guest: its arguments, environment and descriptor
  # table. Descriptors 0 to 2 are the standard streams; preopened directories
  # follow from 3, then listening sockets.
  #
  # The threads of a program share one context, see `Threads`.
  class Context
    getter config : Config
    @descriptors = {} of UInt32 => Descriptor

    def initialize(@config : Config = Config.new)
      @config.validate
      @lock = Sync::RWLock.new
      @started = Time.instant
      @listings = FS::Listings.new(@config.max_listing_memory)
      insert(InputDescriptor.new(InputSource.new(@config.stdin)))
      output_lock = Sync::RWLock.new
      insert(OutputDescriptor.new(@config.stdout, output_lock))
      insert(OutputDescriptor.new(@config.stderr, output_lock))
      @config.preopens.each do |preopen|
        withheld = preopen.read_only ? Rights::MUTATING : Rights::None
        insert(DirectoryDescriptor.new(preopen.directory.dup, Rights::DIRECTORY & ~withheld,
          (Rights::DIRECTORY | Rights::FILE) & ~withheld, preopen.path))
      end
      @config.listeners.each { |server| insert(ListenerDescriptor.new(server)) }
    end

    # :nodoc:
    getter listings : FS::Listings

    # :nodoc:
    # Ready once the program has to end. No call returns to it any more.
    getter ended : Latch = Latch.new

    # :nodoc:
    # Ends calls that wait for something, except for writing to a stream of the
    # host, and closes everything.
    def stop : Nil
      @ended.open
      close
    end

    # Closes everything the guest left open. Files on buffering vfs backends
    # are only guaranteed to be stored after this.
    def close : Nil
      descriptors = @lock.write { @descriptors.values.tap { @descriptors.clear } }
      descriptors.each { |descriptor| close_quietly(descriptor) }
    end

    # :nodoc:
    getter started : Time::Instant

    # :nodoc:
    def descriptor(number : UInt32) : Descriptor
      @lock.read { @descriptors[number]? } || raise CallError.new(Errno::BadDescriptor)
    end

    # :nodoc:
    # Stores *descriptor* under the lowest free number.
    def insert(descriptor : Descriptor) : UInt32
      number = @lock.write do
        next nil if @ended.ready? || @descriptors.size >= @config.max_descriptors
        free = 0_u32
        while @descriptors.has_key?(free)
          free += 1
        end
        @descriptors[free] = descriptor
        free
      end
      return number if number
      close_quietly(descriptor)
      raise CallError.new(Errno::TooManyFiles)
    end

    # :nodoc:
    def remove(number : UInt32) : Descriptor
      @lock.write { @descriptors.delete(number) } || raise CallError.new(Errno::BadDescriptor)
    end

    # :nodoc:
    # Moves *from* onto the open descriptor *to*, closing what was there.
    def renumber(from : UInt32, to : UInt32) : Nil
      replaced = @lock.write do
        source = @descriptors[from]?
        target = @descriptors[to]?
        raise CallError.new(Errno::BadDescriptor) unless source && target
        next nil if from == to
        @descriptors.delete(from)
        @descriptors[to] = source
        target
      end
      close_quietly(replaced) if replaced
    end

    private def close_quietly(descriptor : Descriptor) : Nil
      SystemError.translate { descriptor.close }
    rescue SystemError
      # Nobody is left to report a failed close to.
    end
  end
end
