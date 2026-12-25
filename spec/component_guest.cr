require "../src/awsm-wasi"

# A component that does what a spec tells it, by passing on the WASI functions it
# imports (see `components/`).
class ComponentGuest
  include Awsm::Component

  alias WASI = Awsm::WASI

  private COMPONENTS = {
    2 => load({{ read_file("#{__DIR__}/components/preview2.wat") }}),
    3 => load({{ read_file("#{__DIR__}/components/preview3.wat") }}),
  }

  private LINKER = Linker.new.tap do |linker|
    WASI::Preview2.link(linker)
    WASI::Preview3.link(linker)
  end

  getter host : WASI::Host
  getter store = Store.new
  getter instance : Instance

  private def self.load(text : String) : CompiledComponent
    Awsm::Component.load(Binary::Encoder.encode(Text::Parser.parse(text)))
  end

  def initialize(version : Int32, config = WASI::Config.new)
    @host = @store.attach(WASI::Host.new(config))
    @instance = LINKER.instantiate(@store, COMPONENTS[version])
  end

  # Yields a guest and ends it.
  def self.run(version : Int32, config = WASI::Config.new, & : ComponentGuest ->) : Nil
    guest = new(version, config)
    begin
      yield guest
    ensure
      guest.close
    end
  end

  def close : Nil
    @host.close
    @store.close
  end

  def call(name : String, *args) : Value?
    @instance.call(name, *args)
  end

  # Calls a function that returns a `result`: its value, or a
  # `.failure`.
  def try(name : String, *args) : Value?
    result = call(name, *args).as(Values::Result)
    result.ok? ? result.payload : ComponentGuest.failure(ComponentGuest.name_of(result.payload))
  end

  # Calls a method of a descriptor like `#try`.
  def file(name : String, descriptor : Value, *args) : Value?
    try("filesystem#[method]descriptor.#{name}", descriptor.as(Resource).borrow, *args)
  end

  # Opens a file or directory below *directory*.
  def open(directory : Value, path : String, *flags, access = {"read"}, follow = true) : Value?
    path_flags = V.flags(follow ? ["symlink-follow"] : [] of String)
    file("open-at", directory, path_flags, path, V.flags([*flags] of String), V.flags(access.to_a))
  end

  # The preopened directories.
  def directories : Array(Value)
    call("preopens#get-directories").as(Values::List).items.map(&.as(Values::Tuple).items[0])
  end

  # The name of an enum or variant value.
  def self.name_of(value : Value?) : String
    case value
    when Values::Enum    then value.name
    when Values::Variant then value.name
    else                      raise "no name: #{value.inspect}"
    end
  end

  # What `#try` returns for this error.
  def self.failure(name : String) : Value
    V.error(name)
  end
end
