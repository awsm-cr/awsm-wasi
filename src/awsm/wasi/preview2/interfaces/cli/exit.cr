# WASI Preview 2: wasi:cli/exit@0.2.0
#
# Provides program exit functionality in the WASI Preview 2 component model.
#
# This interface allows a WebAssembly module to terminate its execution with
# a success or failure status. In this implementation, exit is handled by
# raising an exception that can be caught by the host.

module Awsm::WASI::Preview2
  module Interfaces
    module CLI
      # Exit interface for terminating the program
      #
      # Provides a controlled way for programs to exit with a status code.
      module Exit
        # Exit status enumeration
        #
        # Represents the exit status of a program:
        # - `Success`: Program completed successfully (exit code 0)
        # - `Failure`: Program failed (exit code 1)
        enum ExitStatus
          Success
          Failure
        end

        # Exit the program with the specified status
        #
        # This method never returns. It raises an `ExitException` that should
        # be caught by the host to determine the exit code.
        #
        # ```
        # # Exit successfully
        # Exit.exit(ExitStatus::Success)
        #
        # # Exit with failure
        # Exit.exit(ExitStatus::Failure)
        # ```
        def self.exit(status : ExitStatus) : NoReturn
          code = status.success? ? 0 : 1
          raise Preview1::CLI::ExitException.new(code)
        end
      end
    end
  end
end
