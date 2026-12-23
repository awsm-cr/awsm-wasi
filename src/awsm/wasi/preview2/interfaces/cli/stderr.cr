# WASI Preview 2: wasi:cli/stderr@0.2.0
#
# Provides access to standard error (stderr) in the WASI Preview 2 component model.
#
# This interface returns a handle to an output stream resource that can be used
# to write error messages and diagnostic output to the program's standard error.

# WASI Preview 2 (`wasi:*@0.2.0`) namespace.
module Awsm::WASI::Preview2
  # WASI Preview 2 interface implementations (`wasi:*@0.2.0`).
  module Interfaces
    # WASI Preview 2 CLI interfaces (`wasi:cli/*@0.2.0`).
    module CLI
      # Implementation of `wasi:cli/stderr@0.2.0`.
      #
      # Provides access to standard error as an `output-stream` resource handle.
      #
      # ```
      # handle = Awsm::WASI::Preview2::Interfaces::CLI::Stderr.get_stderr(context)
      # stream = context.get_output_stream(handle)
      # ```
      module Stderr
        # Returns the `output-stream` resource handle for standard error.
        #
        # Maps to `wasi:cli/stderr@0.2.0#get-stderr`.
        #
        # - `context`: Active `Preview2::Context`.
        #
        # ```
        # handle = Awsm::WASI::Preview2::Interfaces::CLI::Stderr.get_stderr(context)
        # stream = context.get_output_stream(handle)
        # ```
        def self.get_stderr(context : Context) : UInt32
          context.stderr_handle
        end
      end
    end
  end
end
