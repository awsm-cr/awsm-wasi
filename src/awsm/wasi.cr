# WASI (WebAssembly System Interface) support
#
# This module provides a comprehensive implementation of WASI (WebAssembly System Interface),
# supporting both Preview 1 (snapshot1) and Preview 2 (component model) specifications.
#
# ## What is WASI?
#
# WASI is a standardized system interface for WebAssembly programs that enables:
# - **Portability**: Run WebAssembly modules across different platforms
# - **Security**: Capability-based security model with fine-grained permissions
# - **Modularity**: Well-defined interfaces for system capabilities
#
# ## WASI Versions
#
# ### Preview 1 (snapshot1)
# The current stable WASI version using function-level imports. It provides:
# - File system access with preopened directories
# - Standard I/O streams (stdin, stdout, stderr)
# - Environment variables and command-line arguments
# - Clock and random number generation
#
# ### Preview 2 (0.2.0)
# The next-generation WASI using the component model. Key improvements:
# - Resource-based APIs with proper lifetime management
# - Async I/O support through pollables
# - Better composition through component model
# - More modular interface design
#
# ## Usage
#
# ```
# # Create a WASI Preview 1 context with default settings
# ctx = Awsm::WASI::Preview1::Context.build
#   .default_cli
#   .local_fs
#   .build
#
# # Or use the legacy constructor
# ctx = Awsm::WASI::Preview1::Context.new(
#   args: ["program", "arg1"],
#   env: {"VAR" => "value"},
#   preopen_dirs: ["/tmp"]
# )
# ```

# Common utilities shared between versions
require "./wasi/common/types"
require "./wasi/common/resource_table"
require "./wasi/common/io"

# WASI Preview 1 (snapshot1) - Current implementation
require "./wasi/preview1/types"
require "./wasi/preview1/filesystem"
require "./wasi/preview1/cli"
require "./wasi/preview1/context"

# WASI Preview 2 (0.2.0) - Component model interfaces
require "./wasi/preview2/interfaces/io/streams"
require "./wasi/preview2/interfaces/cli/stdin"
require "./wasi/preview2/interfaces/cli/stdout"
require "./wasi/preview2/interfaces/cli/stderr"
require "./wasi/preview2/interfaces/cli/environment"
require "./wasi/preview2/interfaces/cli/exit"
require "./wasi/preview2/interfaces/clocks/monotonic_clock"
require "./wasi/preview2/interfaces/clocks/wall_clock"
require "./wasi/preview2/interfaces/random/random"
require "./wasi/preview2/interfaces/filesystem/types"
require "./wasi/preview2/context"

# WASI Preview 3 (0.3.0) - Fiber-native async component model interfaces
require "./wasi/preview3/context"

# The main WASI (WebAssembly System Interface) module.
#
# Aggregates shared types alongside the Preview 1 (`wasi_snapshot_preview1`),
# Preview 2 (`wasi:*@0.2.0`), and Preview 3 (`wasi:*@0.3.0`) implementations.
#
# ```
# ctx = Awsm::WASI::Preview2::Context.build
#   .args(["app"])
#   .memory_fs
#   .build
# ```
module Awsm::WASI
  # WASI specification version identifier.
  #
  # Determines which WASI specification to target:
  # - `Preview1`: `wasi_snapshot_preview1` function-level imports (stable, widely supported)
  # - `Preview2`: WASI 0.2.0 component model interfaces (`wasi:*@0.2.0`)
  # - `Preview3`: WASI 0.3.0 fiber-native async component model interfaces (`wasi:*@0.3.0`)
  #
  # ```
  # version = Awsm::WASI::Version::Preview2
  # version.preview2? # => true
  # ```
  enum Version
    Preview1 # wasi_snapshot_preview1 - function-level imports
    Preview2 # WASI 0.2.0 - component model interfaces
    Preview3 # WASI 0.3.0 - async component model interfaces
  end

  # Re-export Preview1 types as WASI types for backward compatibility
  #
  # These aliases provide a stable API surface while allowing the
  # implementation to evolve. New code should prefer explicit
  # `Preview1` or `Preview2` namespaces.
  alias Context = Preview1::Context
  alias CLI = Preview1::CLI
  alias Filesystem = Preview1::Filesystem
  alias Errno = Preview1::Errno
end
