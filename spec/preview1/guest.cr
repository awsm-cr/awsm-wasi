require "../spec_helper"
require "awsm-wat"

# A guest that forwards every preview1 import as an export, so specs can make
# WASI calls through the real linker and a real linear memory.
class Preview1Guest
  alias Errno = Awsm::WASI::Preview1::Errno
  alias Rights = Awsm::WASI::Preview1::Rights

  getter context : Awsm::WASI::Preview1::Context
  @instance : Awsm::Runtime::ModuleInstance
  @signatures : Hash(String, Awsm::Types::FuncType)

  def initialize(config = Awsm::WASI::Config.new, @namespace = Awsm::WASI::Preview1::MODULE)
    @context = Awsm::WASI::Preview1::Context.new(config)
    linker = Awsm::Runtime::Linker.new
    Awsm::WASI::Preview1.link(linker, @context)
    @signatures = linker.module_imports(@namespace).transform_values do |function|
      function.as(Awsm::Runtime::Store::FunctionInstance).type
    end
    imports = [] of String
    # Forwarding through a guest function makes the guest the real caller.
    forwards = [] of String
    @signatures.each_with_index do |(name, type), index|
      params = type.params.types.map(&.to_s.downcase)
      result = "(result i32)" unless type.results.types.empty?
      locals = params.map_with_index { |_, local| "local.get #{local}" }
      imports << %((import "#{@namespace}" "#{name}" (func (param #{params.join(' ')}) #{result})))
      forwards << %((func (param #{params.join(' ')}) #{result} #{locals.join(' ')} call #{index}) (export "#{name}" (func #{@signatures.size + index})))
    end
    wat = "(module #{imports.join('\n')} (memory 2) (export \"memory\" (memory 0)) #{forwards.join('\n')})"
    @instance = linker.instantiate(Awsm::Runtime::Store.new, Awsm::Text::Parser.parse(wat))
  end

  # Calls the WASI function *name*. Strings are stored in memory and passed as
  # a pointer and length.
  def call(name : String, *args) : Errno
    scratch = 0x10000_u32
    values = [] of Awsm::Value
    types = @signatures[name].params.types
    args.each do |arg|
      case arg
      when String
        poke(scratch, arg.to_slice)
        values << Awsm::Value.i32(scratch.to_i32) << Awsm::Value.i32(arg.bytesize)
        scratch += arg.bytesize
      when Int
        values << (types[values.size].i64? ? Awsm::Value.i64(arg.to_i64!) : Awsm::Value.i32(arg.to_i32!))
      else
        value = arg.value
        values << (types[values.size].i64? ? Awsm::Value.i64(value.to_i64!) : Awsm::Value.i32(value.to_i32!))
      end
    end
    Errno.new(@instance.call(name, values)[0].as_i32.to_u16)
  end

  def memory : Awsm::Runtime::Memory
    @instance.store.memory(@instance.memory_addrs[0])
  end

  def poke(address : Int, bytes : Bytes) : Nil
    memory.write(address.to_u32, bytes)
  end

  def poke(address : Int, value : Int) : Nil
    buffer = IO::Memory.new
    buffer.write_bytes(value, IO::ByteFormat::LittleEndian)
    poke(address, buffer.to_slice)
  end

  def peek(address : Int, size : Int) : Bytes
    Bytes.new(size.to_i32).tap { |bytes| memory.read(address.to_u32, bytes) }
  end

  def u32(address : Int) : UInt32
    IO::ByteFormat::LittleEndian.decode(UInt32, peek(address, 4))
  end

  def u64(address : Int) : UInt64
    IO::ByteFormat::LittleEndian.decode(UInt64, peek(address, 8))
  end

  # Opens *path* below *fd* and returns the errno or the new descriptor.
  def open(path : String, fd = 3, rights = Rights::FILE, oflags = 0, follow = true, fdflags = 0) : UInt32 | Errno
    errno = call("path_open", fd, follow ? 1 : 0, path, oflags, rights, 0, fdflags, 0)
    errno.success? ? u32(0) : errno
  end

  # Reads up to *size* bytes from *fd* through a two-element vector.
  def read(fd, size = 64) : String | Errno
    vector(0x100, 0x1000, size)
    errno = call("fd_read", fd, 0x100, 2, 0)
    errno.success? ? String.new(peek(0x1000, u32(0))) : errno
  end

  def write(fd, text : String) : UInt32 | Errno
    poke(0x1000, text.to_slice)
    vector(0x100, 0x1000, text.bytesize)
    errno = call("fd_write", fd, 0x100, 2, 0)
    errno.success? ? u32(0) : errno
  end

  # Splits a buffer into two adjacent iovecs.
  def vector(address, buffer, size)
    half = size // 2
    {buffer, half, buffer + half, size - half}.each_with_index { |value, index| poke(address + index * 4, value.to_i32) }
  end
end
