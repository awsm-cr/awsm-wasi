# WASI Preview 2: wasi:cli/stdout@0.2.0
#
# Provides access to standard output (stdout) in the WASI Preview 2 component model.
#
# This interface returns a handle to an output stream resource that can be used
# to write data to the program's standard output.

module Awsm::WASI::Preview2
  module Interfaces
    module CLI
      # Standard output interface
      #
      # Provides access to stdout as a stream resource. The stream can be
      # written to using the I/O streams interface.
      module Stdout
        # Get the standard output stream handle
        #
        # Returns an output-stream resource handle that can be used to
        # write to stdout.
        #
        # ```
        # handle = Stdout.get_stdout(context)
        # stream = context.get_output_stream(handle)
        # ```
        def self.get_stdout(context : Context) : UInt32
          context.stdout_handle
        end
      end
    end
  end
end
