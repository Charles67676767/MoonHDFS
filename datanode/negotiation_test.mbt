///|
fn negotiation_fixture(
  kind : UInt64,
  size : UInt64,
  offset : UInt64,
) -> Bytes raise @wire.WireError {
  let checksum = @wire.Encoder::new()
  checksum.uint(1, kind)
  checksum.uint(2, size)
  let info = @wire.Encoder::new()
  info.bytes(1, checksum.finish())
  info.uint(2, offset)
  let response = @wire.Encoder::new()
  response.uint(1, 0UL)
  response.bytes(4, info.finish())
  response.finish()
}

///|
test "read response negotiates both CRC kinds and aligned chunk offsets" {
  for (kind, expected) in [(1UL, @checksum.Ieee), (2UL, @checksum.Castagnoli)] {
    let info = @datanode.decode_read_response(
      negotiation_fixture(kind, 512UL, 512UL),
      513UL,
    )
    assert_eq(info.kind, expected)
    assert_eq(info.chunk_offset, 512UL)
    assert_eq(info.bytes_per_checksum, 512)
  }
  assert_eq(@datanode.read_status(), b"\x02\x08\x06")
}

///|
test "wrong alignment and invalid checksum sizes are rejected" {
  for
    fixture in [
      negotiation_fixture(1UL, 0UL, 0UL),
      negotiation_fixture(1UL, 512UL, 1UL),
      negotiation_fixture(1UL, 0xffffffffUL, 0UL),
    ] {
    assert_true(
      try {
        @datanode.decode_read_response(fixture, 513UL) |> ignore
        false
      } catch {
        @wire.Malformed(_) => true
        _ => false
      },
    )
  }
}

///|
test "checksum-free and missing negotiation are not silently accepted" {
  assert_true(
    try {
      @datanode.decode_read_response(negotiation_fixture(0UL, 512UL, 0UL), 0UL)
      |> ignore
      false
    } catch {
      @datanode.UnsupportedChecksum(0U) => true
      _ => false
    },
  )
  assert_true(
    try {
      @datanode.decode_read_response(b"\x08\x00", 0UL) |> ignore
      false
    } catch {
      @wire.Malformed(_) => true
      _ => false
    },
  )
}

///|
test "DataNode access token errors preserve status and message" {
  assert_true(
    try {
      @datanode.decode_read_response(b"\x08\x05\x2a\x06denied", 0UL) |> ignore
      false
    } catch {
      @datanode.Remote(5U, "denied") => true
      _ => false
    },
  )
}
