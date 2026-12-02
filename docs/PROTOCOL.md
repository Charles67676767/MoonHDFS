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
| Read alignment and completion | `hadoop-hdfs-project/hadoop-hdfs-client/src/main/java/org/apache/hadoop/hdfs/client/impl/BlockReaderRemote.java`; `hadoop-hdfs-project/hadoop-hdfs/src/main/java/org/apache/hadoop/hdfs/server/datanode/BlockSender.java` |

The independent tests in `tests/reference_server.py` and `tests/reference_read.py` construct wire messages from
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
        /    \
 ipc + namenode   datanode ---- checksum
        \          /
            wire
```

`client` uses the asynchronous TCP implementation in MoonBit's standard library.
The protocol packages have no socket dependency and can be tested on native,
WasmGC and JavaScript. The DataNode package contains portable protocol components;
the native client connects to DataNodes and streams verified data through an
asynchronous callback.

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
- Block locations preserve extended block identity, replica addresses and opaque
  access tokens. Encrypted/erasure-coded layouts are explicitly unsupported.
- Reads negotiate CRC32/CRC32C and validate chunk alignment, sequence numbers,
  consecutive offsets and the trailing empty packet before sending CHECKSUM_OK.
  Range callbacks receive only the requested bytes after complete chunk checking.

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

`Client::read` allows one active read per client, requests block locations in
windows covering up to 64 MiB of file data, and applies the configured timeout
to each connection/handshake/packet operation. The callback is awaited before
the next packet, providing backpressure. Closing the client also closes its
active DataNode connection. Callback or read failures close the entire client.
Zero-length and EOF reads still query block locations to enforce read permission.
Files must be closed regular replicated files. Concurrent modification does not
provide snapshot consistency; detected file-length changes abort the read.

## Compatibility boundaries

The final delivery scope is defined in [ACCEPTANCE.md](ACCEPTANCE.md), with
Linux x86-64 native and Hadoop 3.4.2 as the baseline. HA, replica failover,
pipeline recovery, append/truncate, synchronization and Kerberos/SASL are required
for final acceptance but remain unimplemented. The earlier SIMPLE, single-NameNode
scope is preserved in [ACCEPTANCE-0.1.2.md](ACCEPTANCE-0.1.2.md). Other target
checks do not extend full cluster compatibility. The following describes the
current 0.1.2 implementation, not completion of the final delivery scope.

TCP validation includes independently encoded Python peers. A Linux workflow
also runs `tests/hadoop_cluster.py` against a real Hadoop 3.4.2 NameNode and three
DataNodes, with both CRC kinds and block-token settings; it saves results and
daemon logs as CI artifacts. It verifies read/write interoperability, filesystem
mutations, full metadata parity, examples and lost packet/completion replies.
`tests/acceptance_resources.py` measures release-build 1 GiB transfers and checks
connection release, cancellation and lease renewal. Compose repeats the functional
suite in a pinned Java 11 image. Results are tied to the tested commit.

File creation/writes, normal write replication pipelines, lease renewal, mkdir,
rename and delete are implemented. Packet acknowledgements must cover all allocated
replicas. A separate IPC connection renews the lease while the source is awaited;
the task group cancels renewal before returning. Successful writes require the
NameNode complete result. Write failures may leave a partial or completed file;
the client does not retry mutations or promise rollback. Source chunks are limited
to 8 MiB, data packets to 32 KiB in the streaming writer, with 512-byte checksum chunks.
Mkdir and create validate absolute paths and permission bits; rename uses an exact
destination without overwrite; deletion requires an explicit recursive flag.
Append/truncate, automatic failover/retries, pipeline recovery,
Kerberos/SASL, SASL privacy protection and logical HA nameservices are required
by the final scope but not implemented in 0.1.2. URI parsing currently accepts explicit
`hdfs://host[:port]/path` endpoints (default port 8020); it does not read Hadoop
XML configuration or discover the active NameNode. File sizes, block identifiers
and timestamps remain UInt64 values, including on JavaScript.
