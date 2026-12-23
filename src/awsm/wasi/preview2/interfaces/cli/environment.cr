# WASI Preview 2: wasi:cli/environment@0.2.0
#
# Provides access to environment variables and command-line arguments in the
# WASI Preview 2 component model.
#
# This interface allows WebAssembly modules to read their execution environment,
# including environment variables, command-line arguments, and the initial
# working directory.

# WASI Preview 2 (`wasi:*@0.2.0`) namespace.
module Awsm::WASI::Preview2
  # WASI Preview 2 interface implementations (`wasi:*@0.2.0`).
  module Interfaces
    # WASI Preview 2 CLI interfaces (`wasi:cli/*@0.2.0`).
    module CLI
      # Implementation of `wasi:cli/environment@0.2.0`.
      #
      # Provides read-only access to the program's environment variables,
      # command-line arguments, and initial working directory.
      #
      # ```
      # ctx = Awsm::WASI::Preview2::Context.build.args(["app"]).build
      # Awsm::WASI::Preview2::Interfaces::CLI::Environment.get_arguments(ctx) # => ["app"]
      # ```
      module Environment
        # Returns all environment variables as an array of `{key, value}` tuples.
        #
        # Maps to `wasi:cli/environment@0.2.0#get-environment`.
        #
        # - `context`: Active `Preview2::Context`.
        #
        # ```
        # env_vars = Awsm::WASI::Preview2::Interfaces::CLI::Environment.get_environment(context)
        # env_vars.each { |key, value| puts "#{key}=#{value}" }
        # ```
        def self.get_environment(context : Context) : Array(Tuple(String, String))
          context.env.to_a
        end

        # Returns the list of command-line arguments passed to the program.
        #
        # Maps to `wasi:cli/environment@0.2.0#get-arguments`.
        #
        # - `context`: Active `Preview2::Context`.
        #
        # ```
        # args = Awsm::WASI::Preview2::Interfaces::CLI::Environment.get_arguments(context)
        # ```
        def self.get_arguments(context : Context) : Array(String)
          context.args
        end

        # Returns the initial working directory path if configured, or `nil`.
        #
        # Maps to `wasi:cli/environment@0.2.0#initial-cwd`.
        #
        # - `context`: Active `Preview2::Context`.
        #
        # ```
        # if cwd = Awsm::WASI::Preview2::Interfaces::CLI::Environment.initial_cwd(context)
        #   puts "Working directory: #{cwd}"
        # end
        # ```
        def self.initial_cwd(context : Context) : String?
          context.initial_cwd
        end
      end
    end
  end
end
