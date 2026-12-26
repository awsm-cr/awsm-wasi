# awsm-wasi

> [!NOTE]
> The sandbox has not had an independent audit. [SECURITY.md](https://github.com/awsm-cr/awsm/blob/main/SECURITY.md) says how to run programs you do not trust.

[![CI](https://github.com/awsm-cr/awsm-wasi/actions/workflows/ci.yml/badge.svg)](https://github.com/awsm-cr/awsm-wasi/actions/workflows/ci.yml)

WASI for modules in [`awsm-runtime`](https://github.com/awsm-cr/awsm-runtime) and components in [`awsm-component-runtime`](https://github.com/awsm-cr/awsm-component-runtime). Files and sockets are capabilities: a guest reaches only the directories and networks its configuration grants.

| Interface | State |
| --- | --- |
| Preview 1 (`wasi_snapshot_preview1`) | All 46 functions |
| `wasi_unstable` | All 45 functions |
| WASI 0.2 | All interfaces of `cli`, `clocks`, `filesystem`, `io`, `random` and `sockets` up to 0.2.12 |
| WASI 0.3 | All interfaces of `cli`, `clocks`, `filesystem`, `random` and `sockets` up to 0.3.3 |

[`awsm-wasi-http`](https://github.com/awsm-cr/awsm-wasi-http) adds `wasi:http`.

## Installation

```yaml
dependencies:
  awsm-wasi:
    github: awsm-cr/awsm-wasi
    version: ~> 0.1.0
```

## Usage

A module that uses preview 1:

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

A component that uses WASI 0.2 or 0.3:

```crystal
require "awsm-wasi"

linker = Awsm::Component::Linker.new
Awsm::WASI::Preview2.link(linker)
Awsm::WASI::Preview3.link(linker)

config = Awsm::WASI::Config.new
config.stdout = STDOUT
config.preopen("/data", vfs: VFS.memory, read_only: true)

store = Awsm::Component::Store.new
host = store.attach(Awsm::WASI::Host.new(config))
component = Awsm::Component.load(File.read("component.wasm").to_slice)
begin
  result = linker.instantiate(store, component).call("wasi:cli/run@0.2.0#run")
  puts result.as(Awsm::Component::Values::Result).ok? ? "succeeded" : "failed"
rescue exit : Awsm::WASI::Exit
  puts "exit code: #{exit.code}"
ensure
  host.close
  store.close
end
```

`Awsm::Engine` in [`awsm`](https://github.com/awsm-cr/awsm) wraps these steps and validates modules first. From another fiber, `Host#stop` followed by `Store#close` ends a component that waits for something.

### Threads

Preview 1 programs compiled for `wasm32-wasip1-threads` start threads with [wasi-threads](https://github.com/WebAssembly/wasi-threads). They can only do so if you allow it:

```crystal
require "awsm-wasi"
require "awsm-wasm"

config = Awsm::WASI::Config.new
config.stdout = STDOUT
config.max_threads = 8 # besides the first
config.thread_context = Fiber::ExecutionContext::Parallel.new("guest", 4)

context = Awsm::WASI::Preview1::Context.new(config)
linker = Awsm::Runtime::Linker.new
Awsm::WASI::Preview1.link(linker, context)

mod = Awsm::Runtime::CompiledModule.new(Awsm::Binary::Parser.parse(File.read("threads.wasm").to_slice))
threads = Awsm::WASI::Preview1::Threads.new(context, mod, linker)
begin
  threads.run { threads.instantiate.call("_start") }
rescue exit : Awsm::WASI::Exit
  puts "exit code: #{exit.code}"
ensure
  threads.close
end
```

- Every thread has an instance and a store of its own. They share the imported memory, which `Threads` makes, and all descriptors.
- Without `thread_context`, threads are fibers that take turns with those of the host.
- A trap or `proc_exit` in any thread, and the return of the first, ends all. So does `Store#interrupt` on the store of the first. Threads that wait for memory, a clock, input or a connection stop at once. One that writes to a stream of the host stops when that returns.
- `max_instructions` is for all threads that a call starts, and `max_total_memory` for all their memories and tables. Each thread may go over the former by 200,000 instructions before it notices. `max_stack_size` and `max_object_memory` are for each thread.
- Your own host functions, clocks and sources of random numbers are called from several threads at once.

## Sandbox

- A new `Config` grants nothing: no arguments, environment, directories or networks, an empty stdin and discarded output.
- Paths are resolved one component at a time beneath the directory they are given for. `..`, absolute paths and symlinks cannot leave it, and host directories are walked with `openat` and `O_NOFOLLOW`, so a concurrent rename cannot either.
- `preopen(path, host: ...)` grants a host directory, `preopen(path, vfs: ...)` a directory of any [`vfs`](https://github.com/virtual-io-cr/vfs) filesystem. `read_only: true` withholds every right that changes files.
- Sockets go through the [`vsock`](https://github.com/virtual-io-cr/vsock) networks in the configuration. `allow_listen = false` lets a component connect but not listen, and `allow_name_lookup = false` stops it from sending DNS queries.
- Clocks advance in steps of `clock_resolution`, 5 µs by default, so that guests learn less from how long things take.
- `max_descriptors` limits what a guest holds open, and how many calls, transfers and closing connections it has in progress. No guest-chosen length is allocated in one piece.
- Guests may share a directory, also between threads, if they use the same `Config`. Granting one `vfs` with `preopen` several times gives each its own view of open files.
- Nothing limits how much a guest stores altogether: give it a filesystem with a quota if that matters. A single file in a `vfs` can have 1 GiB.
- `env`, `args` and `cwd` are what you set; nothing is taken from the host's process. The host's timezone and errors other than WASI's are not revealed.

## Development

```bash
crystal spec
crystal spec -Dmt
crystal tool format --check
```

[`awsm-cli`](https://github.com/awsm-cr/awsm-cli#conformance) tests this shard with the official [wasi-testsuite](https://github.com/WebAssembly/wasi-testsuite), the guest programs of wasmtime, and a check that every function in WASI's WIT files is implemented.

## License

MIT — see [LICENSE](LICENSE).
