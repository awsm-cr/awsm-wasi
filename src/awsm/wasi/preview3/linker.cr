require "../bindings/random"

module Awsm::WASI
  # WASI 0.3: every interface that the `wasi:cli/command` world imports.
  # `wasi:http` is in the `awsm-wasi-http` shard.
  #
  # ```
  # linker = Awsm::Component::Linker.new
  # Awsm::WASI::Preview3.link(linker)
  # ```
  #
  # Each store needs a `Host` attached to it. A linker can hold both versions.
  module Preview3
    # Guests built for any 0.3.x release link against these definitions.
    VERSION = "0.3.0"

    # Defines all interfaces of WASI 0.3 but `wasi:http`.
    def self.link(linker : Component::Linker) : Nil
      ClockInterfaces.define(linker)
      Bindings::RandomInterfaces.define(linker, VERSION, "get-insecure-seed", exact: false)
      CLIInterfaces.define(linker)
      FilesystemInterfaces.define(linker)
      SocketInterfaces.define(linker)
    end
  end
end

require "./clocks"
require "./cli"
require "./filesystem"
require "./sockets"
