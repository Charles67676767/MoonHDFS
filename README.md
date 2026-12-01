# MoonHDFS

MoonHDFS is a MoonBit-native client library for the Hadoop Distributed File System.
Its goal is direct NameNode RPC and DataNode streaming access without a Java client
or a Rust storage runtime in the application.

**Status: pre-alpha, under active development.** The initial implementation is a
protocol foundation. A supported-operation matrix will track implemented and
planned features. Full HDFS read/write compatibility is not claimed.

## Requirements

- MoonBit `moonc >= 1.0.0-rc1`.
- A native C compiler for networking examples.
- A reachable Hadoop 3.x cluster for interoperability checks.

## Development

```sh
moon check --target wasm-gc --deny-warn
moon build --target wasm-gc --deny-warn
moon test --target wasm-gc --deny-warn
```

## Design

Pure protocol packages remain independent of sockets. A native transport connects
them to NameNode and DataNode endpoints. Each parser applies explicit length
limits and returns typed errors for malformed input.

## License

Apache-2.0. Protocol references and attribution are recorded in [NOTICE](NOTICE).
