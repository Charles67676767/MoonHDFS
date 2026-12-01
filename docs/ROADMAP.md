# Roadmap

MoonHDFS aims to make existing HDFS storage accessible from MoonBit applications
through a reusable native client. The stages below describe planned behavior,
not capabilities already delivered.

## Protocol foundation — current

- Bounded Protobuf and Hadoop IPC codecs with typed errors.
- Native SIMPLE NameNode transport, file metadata and directory pages.
- READ_BLOCK request and checked DataNode packet codecs.
- Portable protocol tests, native loopback tests and independent CLI tests.
- Reproducible examples, public API snapshots and multi-target CI.

## Complete read path

- Implement `getBlockLocations` and located-block metadata.
- Connect to DataNodes, negotiate checksum information and stream packets.
- Validate packet sequence/offset and block boundaries, send read completion.
- Provide file readers with range reads, cancellation and backpressure.
- Test empty files, partial reads, multi-block files, corrupt replicas and
  connection loss against a reproducible real Hadoop test cluster.

## Writes and filesystem operations

- Implement create, block allocation, checksum generation, data pipelines,
  acknowledgements, completion and lease handling.
- Add mkdir, rename and delete with explicit filesystem error behavior.
- Exercise uploads/downloads, replica failures and partial writes in integration
  tests; add CLI tools based on the same library interfaces.

## Reliability and release

- Define retry/failover behavior and add HA configuration.
- Add security modes after the SIMPLE read/write path is interoperable.
- Measure streaming throughput, allocation and cancellation behavior.
- Stabilize documented APIs, publish to mooncakes.io and version releases.

Primary usage scenarios are MoonBit data-processing jobs reading HDFS datasets,
small storage-management tools listing and transferring files, and backend
services streaming files from existing Hadoop clusters. Full workflows in these
scenarios depend on the read/write stages above.
