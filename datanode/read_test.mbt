///|
fn golden_packet() -> Bytes {
  b"\x00\x00\x00\x11\x00\x19\x09\x00\x00\x00\x00\x00\x00\x00\x00\x11\x00\x00\x00\x00\x00\x00\x00\x00\x18\x00\x25\x09\x00\x00\x00\xe3\x06\x92\x83123456789"
}

///|
test "READ_BLOCK uses protocol version 28 and operation 81" {
  let block = @datanode.Block::new("BP-test", 7UL, 3UL, 100UL)
  let token = @datanode.Token::new(b"id", b"secret", "HDFS_BLOCK_TOKEN", "")
  let request = @datanode.read_block_request(
    block, token, "moonhdfs-client", 10UL, 20UL,
  )
  assert_eq(request[:3].to_owned(), b"\x00\x1c\x51")
  let cursor = @wire.Decoder::new(request[3:])
  let fields = @wire.decode_fields(cursor.delimited())
  assert_eq(fields[1].uint(), 10UL)
  assert_eq(fields[2].uint(), 20UL)
  assert_true(fields[3].boolean())
  assert_eq(cursor.remaining(), 0)
}

///|
test "read range arithmetic cannot wrap around" {
  let block = @datanode.Block::new("BP-test", 1UL, 1UL, 100UL)
  let token = @datanode.Token::new(b"", b"", "", "")
  assert_true(
    try {
      @datanode.read_block_request(
        block, token, "client", 99UL, 0xffffffffffffffffUL,
      )
      |> ignore
      false
    } catch {
      @wire.Malformed(_) => true
      _ => false
    },
  )
}

///|
test "DataNode packet golden vector validates CRC32C and fixed-width fields" {
  let packet = @datanode.decode_read_packet(
    golden_packet(),
    512,
    @checksum.Castagnoli,
  )
  assert_eq(packet.header.offset, 0UL)
  assert_eq(packet.header.sequence, 0UL)
  assert_eq(packet.header.data_length, 9)
  assert_true(!packet.header.last)
  assert_eq(packet.data, b"123456789")
}

///|
test "packet truncation and corruption cannot yield data" {
  let original = golden_packet()
  for length in 0..<original.length() {
    assert_true(
      try {
        @datanode.decode_read_packet(
          original[:length],
          512,
          @checksum.Castagnoli,
        )
        |> ignore
        false
      } catch {
        _ => true
      },
    )
  }
  let corrupted = original[:original.length() - 1].to_owned() + b"x"
  assert_true(
    try {
      @datanode.decode_read_packet(corrupted, 512, @checksum.Castagnoli)
      |> ignore
      false
    } catch {
      @checksum.Mismatch(..) => true
      _ => false
    },
  )
}

///|
test "terminal packets must be empty and required fixed fields must exist" {
  assert_true(
    try {
      @datanode.decode_packet_header(b"\x08\x00") |> ignore
      false
    } catch {
      @wire.Malformed(_) => true
      _ => false
    },
  )
  let header = @wire.Encoder::new()
  header.fixed64(1, 0UL)
  header.fixed64(2, 1UL)
  header.boolean(3, true)
  header.fixed32(4, 9U)
  assert_true(
    try {
      @datanode.decode_packet_header(header.finish()) |> ignore
      false
    } catch {
      @wire.Malformed(_) => true
      _ => false
    },
  )
}
