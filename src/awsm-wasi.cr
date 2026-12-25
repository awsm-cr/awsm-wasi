require "awsm-runtime"
require "awsm-component-runtime"

# WebAssembly in pure Crystal, made of the shards at https://github.com/awsm-cr.
module Awsm
  # The WebAssembly System Interface: how guests reach files, clocks, sockets and
  # the like. A guest reaches nothing but what its `Config` grants.
  #
  # `Preview1` is for core modules, `Preview2` and `Preview3` are for components.
  module WASI
    # What a guest can be given as its files. `HostDirectory` is a directory of
    # the host and `VFSDirectory` one of a virtual filesystem; subclass
    # `Directory` and `File` for anything else.
    module FS
    end

    # WASI 0.1, also known as `wasi_snapshot_preview1`, for core modules.
    module Preview1
    end

    # :nodoc:
    module Sockets
    end

    # :nodoc:
    module Streams
    end
  end
end

require "./awsm/wasi"
