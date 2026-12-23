# WASI Preview 2: wasi:cli/stdin@0.2.0
#
# Provides access to standard input (stdin) in the WASI Preview 2 component model.
#
# This interface returns a handle to an input stream resource that can be used
# to read data from the program's standard input.

# WASI Preview 2 (`wasi:*@0.2.0`) namespace.
module Awsm::WASI::Preview2
  # WASI Preview 2 interface implementations (`wasi:*@0.2.0`).
  module Interfaces
    # Command-line interface modules for WASI Preview 2 (`wasi:cli/*@0.2.0`).
    #
    # ```
    # handle = Awsm::WASI::Preview2::Interfaces::CLI::Stdin.get_stdin(context)
    # ```
    module CLI
      # Implementation of `wasi:cli/stdin@0.2.0`.
      #
      # Provides access to standard input as an `input-stream` resource handle.
      #
      # ```
      # handle = Awsm::WASI::Preview2::Interfaces::CLI::Stdin.get_stdin(context)
      # stream = context.get_input_stream(handle)
      # ```
      module Stdin
        # Returns the `input-stream` resource handle for standard input.
        #
        # Maps to `wasi:cli/stdin@0.2.0#get-stdin`.
        #
        # - `context`: Active `Preview2::Context`.
        #
        # ```
        # handle = Awsm::WASI::Preview2::Interfaces::CLI::Stdin.get_stdin(context)
        # stream = context.get_input_stream(handle)
        # ```
        def self.get_stdin(context : Context) : UInt32
          context.stdin_handle
        end
      end
    end
  end
end
