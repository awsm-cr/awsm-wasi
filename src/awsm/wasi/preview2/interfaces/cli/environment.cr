# WASI Preview 2: wasi:cli/environment@0.2.0
#
# Provides access to environment variables and command-line arguments in the
# WASI Preview 2 component model.
#
# This interface allows WebAssembly modules to read their execution environment,
# including environment variables, command-line arguments, and the initial
# working directory.

module Awsm::WASI::Preview2
  module Interfaces
    module CLI
      # Environment interface for accessing process environment
      #
      # Provides read-only access to the program's environment variables,
      # command-line arguments, and initial working directory.
      module Environment
        # Get all environment variables
        #
        # Returns a list of (key, value) tuples representing all environment
        # variables available to the program.
        #
        # ```
        # env_vars = Environment.get_environment(context)
        # env_vars.each do |key, value|
        #   puts "#{key}=#{value}"
        # end
        # ```
        def self.get_environment(context : Context) : Array(Tuple(String, String))
          context.env.to_a
        end

        # Get command-line arguments
        #
        # Returns the list of command-line arguments passed to the program.
        # By convention, the first argument is the program name.
        #
        # ```
        # args = Environment.get_arguments(context)
        # puts "Program: #{args[0]}"
        # ```
        def self.get_arguments(context : Context) : Array(String)
          context.args
        end

        # Get initial working directory
        #
        # Returns the initial working directory path if one was set, or `nil`
        # if no initial directory was specified. This represents the directory
        # the program should consider as its starting location.
        #
        # ```
        # if cwd = Environment.initial_cwd(context)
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
