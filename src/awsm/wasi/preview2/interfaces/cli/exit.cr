# WASI Preview 2: wasi:cli/exit@0.2.0
#
# Provides program exit functionality in the WASI Preview 2 component model.
#
# This interface allows a WebAssembly module to terminate its execution with
# a success or failure status. In this implementation, exit is handled by
# raising an exception that can be caught by the host.

# WASI Preview 2 (`wasi:*@0.2.0`) namespace.
module Awsm::WASI::Preview2
  # WASI Preview 2 interface implementations (`wasi:*@0.2.0`).
  module Interfaces
    # WASI Preview 2 CLI interfaces (`wasi:cli/*@0.2.0`).
    module CLI
      # Implementation of `wasi:cli/exit@0.2.0`.
      #
      # Provides a controlled way for WebAssembly components to terminate with a
      # success or failure status by raising `Preview1::CLI::ExitException`.
      #
      # ```
      # begin
      #   Awsm::WASI::Preview2::Interfaces::CLI::Exit.exit(
      #     Awsm::WASI::Preview2::Interfaces::CLI::Exit::ExitStatus::Success
      #   )
      # rescue ex : Awsm::WASI::Preview1::CLI::ExitException
      #   ex.code # => 0
      # end
      # ```
      module Exit
        # Exit status enumeration mapping to `result<_, _>` in `wasi:cli/exit@0.2.0`.
        #
        # - `Success`: Program completed successfully (exit code `0`)
        # - `Failure`: Program failed (exit code `1`)
        #
        # ```
        # status = Awsm::WASI::Preview2::Interfaces::CLI::Exit::ExitStatus::Success
        # status.success? # => true
        # ```
        enum ExitStatus
          Success
          Failure
        end

        # Exits the program with the specified `status`.
        #
        # Maps to `wasi:cli/exit@0.2.0#exit`. Raises `Preview1::CLI::ExitException`
        # with code `0` for `ExitStatus::Success` or `1` for `ExitStatus::Failure`.
        #
        # - `status`: `ExitStatus::Success` or `ExitStatus::Failure`.
        #
        # ```
        # Awsm::WASI::Preview2::Interfaces::CLI::Exit.exit(
        #   Awsm::WASI::Preview2::Interfaces::CLI::Exit::ExitStatus::Success
        # )
        # ```
        def self.exit(status : ExitStatus) : NoReturn
          code = status.success? ? 0 : 1
          raise Preview1::CLI::ExitException.new(code)
        end
      end
    end
  end
end
