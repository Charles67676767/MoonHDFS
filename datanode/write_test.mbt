///|
test "write packets reuse checked read framing for both checksum kinds" {
  for kind in [@checksum.Ieee, @checksum.Castagnoli] {
    let bytes = @datanode.write_packet(b"abc", 512UL, 2UL, false, kind)
    let decoded = @datanode.decode_read_packet(bytes, 512, kind)
    assert_eq(decoded.data, b"abc")
    assert_eq(decoded.header.sequence, 2UL)
    assert_eq(decoded.header.offset, 512UL)
  }
}

///|
test "pipeline ack verifies every replica and the signed sequence" {
  @datanode.check_pipeline_ack(b"\x08\x04\x10\x00\x10\x00\x10\x00", 2UL, 3)
  @datanode.check_pipeline_ack(b"\x08\x04\x12\x03\x00\x00\x00", 2UL, 3)
  for bytes in [b"\x08\x02\x10\x00", b"\x08\x04\x10\x00"] {
    assert_true(
      try {
        @datanode.check_pipeline_ack(bytes, 2UL, 3)
        false
      } catch {
        @wire.Malformed(_) => true
        _ => false
      },
    )
  }
  assert_true(
    try {
      @datanode.check_pipeline_ack(b"\x08\x04\x10\x02", 2UL, 1)
      false
    } catch {
      @datanode.Remote(2U, _) => true
      _ => false
    },
  )
}
