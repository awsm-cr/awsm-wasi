# awsm-wasi

> [!WARNING]
> **Experimental.** WASI Preview 1 is new and unaudited; do not rely on it as a security sandbox yet. WASI 0.2 and 0.3 cannot be used by a guest yet. **Do not run untrusted WebAssembly with it.**

[![CI](https://github.com/awsm-cr/awsm-wasi/actions/workflows/ci.yml/badge.svg)](https://github.com/awsm-cr/awsm-wasi/actions/workflows/ci.yml)

WASI host functions for [`awsm-runtime`](https://github.com/awsm-cr/awsm-runtime) guests. Files and sockets are capabilities: a guest reaches only the directories and networks its configuration grants.

| Interface | State |
| --- | --- |
| Preview 1 (`wasi_snapshot_preview1`) | All 46 functions |
| `wasi_unstable` | All 45 functions |
| WASI 0.2 and 0.3 | Not available yet; they need component instantiation in `awsm-component-runtime` |

## Installation

```yaml
dependencies:
  awsm-wasi:
    github: awsm-cr/awsm-wasi
```

## Usage

```crystal
require "awsm-wasi"
require "awsm-wasm"

config = Awsm::WASI::Config.new
config.args = ["guest"]
config.stdout = STDOUT
config.preopen("/scratch", vfs: VFS.memory)

context = Awsm::WASI::Preview1::Context.new(config)
linker = Awsm::Runtime::Linker.new
Awsm::WASI::Preview1.link(linker, context)

mod = Awsm::Binary::Parser.parse(File.read("program.wasm").to_slice)
begin
  Awsm::Runtime::ModuleInstance.new(Awsm::Runtime::Store.new, mod, linker).call("_start")
rescue exit : Awsm::WASI::Exit
  puts "exit code: #{exit.code}"
ensure
  context.close
end
```

`Awsm::Engine` in [`awsm`](https://github.com/awsm-cr/awsm) wraps these steps and validates the module first.

## Sandbox

- A new `Config` grants nothing: no arguments, environment, directories or networks, an empty stdin and discarded output.
- Paths are resolved one component at a time beneath the directory they are given for. `..`, absolute paths and symlinks cannot leave it, and host directories are walked with `openat` and `O_NOFOLLOW`, so a concurrent rename cannot either.
- `preopen(path, host: ...)` grants a host directory, `preopen(path, vfs: ...)` a directory of any [`vfs`](https://github.com/virtual-io-cr/vfs) filesystem. `read_only: true` withholds every right that changes files.
- Sockets go through the [`vsock`](https://github.com/virtual-io-cr/vsock) networks in the configuration.
- Open descriptors are limited by `max_descriptors`, and no guest-chosen length is allocated in one piece.

## Development

```bash
crystal spec
crystal spec -Dmt
crystal tool format --check
```

The official [wasi-testsuite](https://github.com/WebAssembly/wasi-testsuite) runs against this shard in [`awsm-cli`](https://github.com/awsm-cr/awsm-cli/tree/main/conformance/wasi).

## License

MIT — see [LICENSE](LICENSE).
