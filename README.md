# awsm-wasi

[![CI](https://github.com/awsm-cr/awsm-wasi/actions/workflows/ci.yml/badge.svg)](https://github.com/awsm-cr/awsm-wasi/actions/workflows/ci.yml)

Virtualized **WASI Preview 1**, **Preview 2**, and **Preview 3** (async streams/futures) implementations for Crystal, fully contained via [`vfs`](https://github.com/virtual-io-cr/vfs) and [`vsock`](https://github.com/virtual-io-cr/vsock).

Part of the [`awsm-cr`](https://github.com/awsm-cr) ecosystem.

## Installation

```yaml
dependencies:
  awsm-wasi:
    github: awsm-cr/awsm-wasi
```

## Usage

```crystal
require "awsm-wasi"

ctx = Awsm::WASI::Preview3::Context.build
  .memory_vfs
  .memory_sockets
  .args(["app", "--flag"])
  .env({"ENV" => "sandbox"})
  .build
```

## License

MIT — see [LICENSE](LICENSE).
