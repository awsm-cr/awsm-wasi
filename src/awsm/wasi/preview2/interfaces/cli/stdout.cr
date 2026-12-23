# WASI Preview 2: wasi:cli/stdout@0.2.0
#
# Provides access to standard output (stdout) in the WASI Preview 2 component model.
#
# This interface returns a handle to an output stream resource that can be used
# to write data to the program's standard output.

# WASI Preview 2 (`wasi:*@0.2.0`) namespace.
module Awsm::WASI::Preview2
  # WASI Preview 2 interface implementations (`wasi:*@0.2.0`).
  module Interfaces
    # WASI Preview 2 CLI interfaces (`wasi:cli/*@0.2.0`).
    module CLI
      # Implementation of `wasi:cli/stdout@0.2.0`.
      #
      # Provides access to standard output as an `output-stream` resource handle.
      #
      # ```
      # handle = Awsm::WASI::Preview2::Interfaces::CLI::Stdout.get_stdout(context)
      # stream = context.get_output_stream(handle)
      # ```
      module Stdout
        # Returns the `output-stream` resource handle for standard output.
        #
        # Maps to `wasi:cli/stdout@0.2.0#get-stdout`.
        #
        # - `context`: Active `Preview2::Context`.
        #
        # ```
        # handle = Awsm::WASI::Preview2::Interfaces::CLI::Stdout.get_stdout(context)
        # stream = context.get_output_stream(handle)
        # ```
        def self.get_stdout(context : Context) : UInt32
          context.stdout_handle
        end
      end
    end
  end
end
