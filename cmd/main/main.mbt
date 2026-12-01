///|
fn main {
  let endpoint = @config.parse_uri("hdfs://localhost:8020/a")
  let request = @ipc.encode_request(
    0,
    b"0123456789abcdef",
    "getFileInfo",
    @namenode.file_info_request(endpoint.path),
  )
  println("NameNode: \{endpoint.host}:\{endpoint.port}\{endpoint.path}")
  println("Encoded getFileInfo frame: \{request.length()} bytes")
  // A fixed HdfsFileStatusProto fixture, not a live server response.
  let status = @namenode.decode_file_status(
    b"\x08\x02\x12\x01a\x18\x03\x22\x03\x08\xa4\x03\x2a\x04hdfs\x32\x05users\x38\x01\x40\x02",
  )
  println("Fixture file: \{status.name_string()}, length=\{status.length}")
  @checksum.verify_chunks(b"abc", b"\x35\x24\x41\xc2", 512, @checksum.Ieee)
  println("CRC32 verified for fixture data: abc")
}
