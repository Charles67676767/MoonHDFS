///|
test "protobuf unsigned varint golden vectors" {
  assert_eq(@wire.encode_varint(0UL), b"\x00")
  assert_eq(@wire.encode_varint(127UL), b"\x7f")
  assert_eq(@wire.encode_varint(128UL), b"\x80\x01")
  assert_eq(@wire.encode_varint(300UL), b"\xac\x02")
  assert_eq(
    @wire.encode_varint(0xffffffffffffffffUL),
    b"\xff\xff\xff\xff\xff\xff\xff\xff\xff\x01",
  )
}

///|
test "protobuf wire types have the standard byte layout" {
  let e = @wire.Encoder::new()
  e.uint(1, 150UL)
  e.string(2, "abc")
  e.fixed32(3, 0x12345678U)
  e.fixed64(4, 0x0102030405060708UL)
  assert_eq(
    e.finish(),
    b"\x08\x96\x01\x12\x03abc\x1d\x78\x56\x34\x12\x21\x08\x07\x06\x05\x04\x03\x02\x01",
  )
}

///|
test "zigzag handles negative call IDs and integer extrema" {
  let e = @wire.Encoder::new()
  e.sint32(1, -3)
  e.sint32(2, -2147483648)
  e.sint32(3, 2147483647)
  assert_eq(
    e.finish(),
    b"\x08\x05\x10\xff\xff\xff\xff\x0f\x18\xfe\xff\xff\xff\x0f",
  )
}

///|
test "encoder rejects invalid tags and excessive field sizes without partial writes" {
  let e = @wire.Encoder::with_limits(
    @wire.Limits::new(max_message_bytes=8, max_field_bytes=3),
  )
  assert_true(
    try {
      e.uint(0, 1UL)
      false
    } catch {
      @wire.Malformed(_) => true
      _ => false
    },
  )
  assert_true(
    try {
      e.bytes(1, b"1234")
      false
    } catch {
      @wire.LimitExceeded(_) => true
      _ => false
    },
  )
  assert_eq(e.finish(), b"")
  e.bytes(1, b"abc")
  let saved = e.finish()
  e.uint(2, 1UL)
  assert_eq(saved, b"\x0a\x03abc")
  assert_true(
    try {
      e.uint(3, 1UL)
      false
    } catch {
      @wire.LimitExceeded(_) => true
      _ => false
    },
  )
  assert_eq(e.finish(), b"\x0a\x03abc\x10\x01")
}

///|
test "delimited messages include a varint byte length" {
  assert_eq(@wire.delimit(b"abc"), b"\x03abc")
  assert_eq(@wire.delimit(b""), b"\x00")
}
