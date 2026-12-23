# WASI Preview 2: wasi:cli/stderr@0.2.0
#
# Provides access to standard error (stderr) in the WASI Preview 2 component model.
#
# This interface returns a handle to an output stream resource that can be used
# to write error messages and diagnostic output to the program's standard error.

module Awsm::WASI::Preview2
  module Interfaces
    module CLI
      # Standard error interface
      #
      # Provides access to stderr as a stream resource. The stream can be
      # written to using the I/O streams interface.
      module Stderr
        # Get the standard error stream handle
        #
        # Returns an output-stream resource handle that can be used to
        # write to stderr.
        #
        # ```
        # handle = Stderr.get_stderr(context)
        # stream = context.get_output_stream(handle)
        # ```
        def self.get_stderr(context : Context) : UInt32
          context.stderr_handle
        end
      end
    end
  end
end
