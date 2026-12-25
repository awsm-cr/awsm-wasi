require "../bindings/random"

module Awsm::WASI
  # WASI 0.2: every interface that the `wasi:cli/command` world imports.
  # `wasi:http` is in the `awsm-wasi-http` shard.
  #
  # ```
  # linker = Awsm::Component::Linker.new
  # Awsm::WASI::Preview2.link(linker)
  # ```
  #
  # Each store needs a `Host` attached to it.
  module Preview2
    # Guests built for any 0.2.x release link against these definitions.
    VERSION = "0.2.0"

    # Defines all interfaces of WASI 0.2 but `wasi:http`.
    def self.link(linker : Component::Linker) : Nil
      IOInterfaces.define(linker)
      ClockInterfaces.define(linker)
      Bindings::RandomInterfaces.define(linker, VERSION, "insecure-seed", exact: true)
      CLIInterfaces.define(linker)
      FilesystemInterfaces.define(linker)
      SocketInterfaces.define(linker)
    end
  end
end

require "./io"
require "./clocks"
require "./cli"
require "./filesystem"
require "./sockets"
