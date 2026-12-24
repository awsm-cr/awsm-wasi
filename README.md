# awsm-wasi

> [!WARNING]
> **Experimental.** WASI Preview 1 is incomplete and is **not a security sandbox** yet. WASI 0.2 and 0.3 cannot be used by a guest yet. **Do not run untrusted WebAssembly with it.**

[![CI](https://github.com/awsm-cr/awsm-wasi/actions/workflows/ci.yml/badge.svg)](https://github.com/awsm-cr/awsm-wasi/actions/workflows/ci.yml)

Virtualized **WASI Preview 1**, **WASI Preview 2**, and **WASI Preview 3** (async `stream<T>` / `future<T>`) implementations for Crystal.

All filesystem and network I/O is fully contained through [`vfs`](https://github.com/virtual-io-cr/vfs) and [`vsock`](https://github.com/virtual-io-cr/vsock), enabling hermetic in-memory sandboxes, root-jailed host directories, or filtered/monitored networking with zero OS-level leaks and full Crystal Fiber compatibility.

## Features & Capabilities

- **WASI Preview 1 (`Awsm::WASI::Preview1`)**:
  - Core `wasi_snapshot_preview1` linear-memory syscalls: CLI (`args_get`, `args_sizes_get`, `environ_get`, `environ_sizes_get`, `proc_exit`), filesystem (`fd_read`, `fd_write`, `fd_seek`, `fd_close`, `fd_prestat_get`, `path_open`, `path_filestat_get`, `path_create_directory`, `path_unlink_file`, `path_rename`, etc.), clocks, and random
- **WASI Preview 2 (`Awsm::WASI::Preview2`)**:
  - Component Model interfaces: `wasi:cli/*` (`stdin`, `stdout`, `stderr`, `environment`, `exit`), `wasi:io/streams`, `wasi:io/poll`, `wasi:clocks/{monotonic-clock,wall-clock}`, `wasi:random/random`, `wasi:filesystem/types`, and `wasi:sockets/{network,tcp,udp,ip-name-lookup}`
  - Fluent builder API (`WASI::Preview2::Context.build`)
- **WASI Preview 3 (`Awsm::WASI::Preview3`)**:
  - Async Component Model interfaces built on `AsyncStream` / `AsyncFuture`:
    - `wasi:clocks@0.3.0` (`wait-for`, `wait-until` using non-blocking Fiber sleep)
    - `wasi:random@0.3.0` (CSPRNG via `Random::Secure`)
    - `wasi:cli@0.3.0` (async `stdin`/`stdout`/`stderr` streams)
    - `wasi:filesystem@0.3.0` (async `read-via-stream` / `write-via-stream` backed by `VFS`)
    - `wasi:sockets@0.3.0` (async TCP `listen`/`connect`/`send`/`receive` backed by `VSock`)
- **Thread/Fiber-Safe Resource Management**:
  - `ResourceTable(T)` synchronized with `Sync::RWLock` for `-Dmt` multi-threading safety

## Installation

Add `awsm-wasi` to your `shard.yml`:

```yaml
dependencies:
  awsm-wasi:
    github: awsm-cr/awsm-wasi
```

Run `shards install`.

## Usage

### Hermetic WASI 0.3 Sandbox (In-Memory VFS + VSock)

```crystal
require "awsm-wasi"

ctx = Awsm::WASI::Preview3::Context.build
  .memory_vfs
  .memory_sockets
  .args(["my-app", "--mode=sandbox"])
  .env({"APP_ENV" => "production"})
  .build

# Write and read via async WASI 0.3 filesystem streams (never touches host disk)
root = ctx.preopen_root
data = Awsm::Component::AsyncRuntime::AsyncStream(UInt8).from_bytes("sandboxed!".to_slice)
root.write_via_stream("/hello.txt", data).unwrap
read_stream, _done = root.read_via_stream("/hello.txt")
puts String.new(read_stream.collect_bytes) # => "sandboxed!"
```

### Root-Jailed Host Directory + Filtered Networking

```crystal
require "awsm-wasi"

jailed_fs = VFS.local("/srv/sandbox/tenant-1") # blocks '..' & symlink escapes

tcp = VSock::TCP::Network.new(
  VSock::TCP::Providers::Filtering.new(VSock::TCP::Providers::System.new) do |rules|
    rules.block_private_networks!
    rules.allow_only_hosts("api.example.com")
    rules.allow_only_ports(443)
  end
)

ctx = Awsm::WASI::Preview3::Context.build
  .vfs(jailed_fs)
  .tcp(tcp)
  .build
```

## Development & Testing

```bash
crystal spec
crystal spec -Dmt
crystal tool format --check
```

## License

MIT — see [LICENSE](LICENSE).
