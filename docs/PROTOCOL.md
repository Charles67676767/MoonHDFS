# Protocol scope and references

MoonHDFS implements client-side wire messages in MoonBit. The reference baseline
is [Apache Hadoop 3.4.2](https://github.com/apache/hadoop/tree/rel/release-3.4.2),
under the [Apache License 2.0](https://github.com/apache/hadoop/blob/rel/release-3.4.2/LICENSE.txt).
The project does not bundle Hadoop Java clients or servers, and is not a
line-by-line translation of the Java implementation.

## Source map

Paths below refer to the Hadoop release tag linked above.

| MoonHDFS package | Upstream definitions |
| --- | --- |
| `ipc` | `hadoop-common-project/hadoop-common/src/main/proto/RpcHeader.proto`, `IpcConnectionContext.proto`, `ProtobufRpcEngine.proto` |
| `namenode` | `hadoop-hdfs-project/hadoop-hdfs-client/src/main/proto/ClientNamenodeProtocol.proto`, `hdfs.proto` |
| `datanode` | `hadoop-hdfs-project/hadoop-hdfs-client/src/main/proto/datatransfer.proto`, `hdfs.proto`; `hadoop-common-project/hadoop-common/src/main/proto/Security.proto` |
| Data transfer preamble | `hadoop-hdfs-project/hadoop-hdfs-client/src/main/java/org/apache/hadoop/hdfs/protocol/datatransfer/DataTransferProtocol.java`, `Op.java` |

The independent tests in `tests/reference_server.py` construct wire messages from
these field numbers using Python's standard library. CRC tests also use the
published `123456789` check values: CRC32 `0xCBF43926`, CRC32C `0xE3069283`.
The fixed DataNode packet fixture checks the network length, little-endian
Protobuf fixed-width header, checksum area and payload independently of the
READ_BLOCK request encoder.

## Architecture

```text
native CLI / application
          |
        client ---- config
          |
   ipc + namenode                 datanode ---- checksum
          |                           |
          +----------- wire ----------+
```

`client` uses the asynchronous TCP implementation in MoonBit's standard library.
The protocol packages have no socket dependency and can be tested on native,
WasmGC and JavaScript. The DataNode package is currently a protocol component;
the native client does not yet connect to DataNodes or return file contents.

## Implemented wire behavior

- Hadoop IPC v9 preamble `hrpc 09 00 00`, with service class zero and SIMPLE
  authentication. A context call uses ID -3. Application call IDs start at zero.
- Protobuf RPC request headers declare `org.apache.hadoop.hdfs.protocol.ClientProtocol`
  with version 1. Requests and responses use length-delimited Protobuf messages
  inside four-byte big-endian transport frames.
- Response decoding validates call ID and RPC status, rejects trailing bytes,
  and exposes remote exception class, message and fatal status.
- `getFileInfo` and `getListing` support missing optional results. Metadata
  decoding checks required fields and tolerates unknown field numbers.
- Directory continuation is the last entry's raw name bytes, without Unicode
  normalization or text conversion.
- READ_BLOCK requests use data-transfer version 28 and opcode 81, an extended
  block identity, block token, offset, length and checksum request flag.
- Complete DataNode packets validate packet/header lengths, required header
  fields, nonnegative offsets, terminal packet data length and CRC32/CRC32C.

## Resource and lifecycle rules

Default limits are 8 MiB per message, 4 MiB per length-delimited field and 65,536
fields per decoder. Callers may provide lower or higher positive limits through
`wire.Limits`. Network frame lengths are checked before reading their payloads.
The frame decoder accepts fragmented/coalesced input and rejects incomplete EOF;
it must be discarded after a framing error. Protobuf groups are unsupported.
Limits apply to each decoder/message, not to an entire application session.

The native client permits one outstanding RPC per connection. Concurrent calls,
closed connections and exhausted call IDs are explicit errors. Connect and RPC
operations have a configurable timeout (10 seconds by default). An RPC/network
failure closes the connection; the client currently performs no automatic retry.
`close` is idempotent. Random 16-byte client IDs come from the standard library;
tests may inject a fixed ID.

## Compatibility boundaries

The delivery scope of the first complete release is fixed in
[ACCEPTANCE.md](ACCEPTANCE.md): Linux x86-64 native, Hadoop 3.4.2, SIMPLE
authentication, one NameNode and three DataNodes. Other target checks have the
specific coverage described there; they do not extend the cluster compatibility
claim. The following describes current implementation status, not completion
of that release scope.

Current TCP validation uses controlled loopback peers, including an independently
encoded Python peer. A real Hadoop cluster has not yet been used to establish
end-to-end interoperability. The API is experimental and may change before a
stable release.

Required for that release but not yet implemented: block-location discovery,
DataNode network sessions, read-status acknowledgements, complete file
reads/writes, lease renewal, normal replication pipelines, mkdir, rename and
delete. Append/truncate, automatic failover/retries, pipeline recovery,
Kerberos/SASL, encrypted transport and logical HA nameservices are outside the
first complete release scope. URI parsing accepts explicit
`hdfs://host[:port]/path` endpoints (default port 8020); it does not read Hadoop
XML configuration or discover the active NameNode. File sizes, block identifiers
and timestamps remain UInt64 values, including on JavaScript.
