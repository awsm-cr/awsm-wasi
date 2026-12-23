# WASI Preview 2: wasi:cli/stdin@0.2.0
#
# Provides access to standard input (stdin) in the WASI Preview 2 component model.
#
# This interface returns a handle to an input stream resource that can be used
# to read data from the program's standard input.

module Awsm::WASI::Preview2
  module Interfaces
    # Command-line interface modules for WASI Preview 2
    module CLI
      # Standard input interface
      #
      # Provides access to stdin as a stream resource. The stream can be
      # read from using the I/O streams interface.
      module Stdin
        # Get the standard input stream handle
        #
        # Returns an input-stream resource handle that can be used to
        # read from stdin.
        #
        # ```
        # handle = Stdin.get_stdin(context)
        # stream = context.get_input_stream(handle)
        # ```
        def self.get_stdin(context : Context) : UInt32
          context.stdin_handle
        end
      end
    end
  end
end
