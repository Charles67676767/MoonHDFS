///|
test "decode external protobuf scalar golden bytes" {
  let fields = @wire.decode_fields(
    b"\x08\x96\x01\x12\x03abc\x1d\x78\x56\x34\x12\x21\x08\x07\x06\x05\x04\x03\x02\x01",
  )
  assert_eq(fields.length(), 4)
  assert_eq(fields[0].uint(), 150UL)
  assert_eq(fields[1].string(), "abc")
  assert_eq(fields[2].value, @wire.Fixed32(0x12345678U))
  assert_eq(fields[3].value, @wire.Fixed64(0x0102030405060708UL))
}

///|
test "decoder rejects every truncated prefix of a complete length field" {
  let message = b"\x0a\x05hello"
  for length in 1..<message.length() {
    assert_true(
      try {
        @wire.decode_fields(message[:length]) |> ignore
        false
      } catch {
        @wire.Truncated => true
        _ => false
      },
    )
  }
}

///|
test "malformed tags wire types and overflowing integers fail safely" {
  for
    message in [
      b"\x00", b"\x0b", b"\x0f", b"\x08\xff\xff\xff\xff\xff\xff\xff\xff\xff\x02",
    ] {
    assert_true(
      try {
        @wire.decode_fields(message) |> ignore
        false
      } catch {
        @wire.Malformed(_) => true
        _ => false
      },
    )
  }
}

///|
test "field counts and declared lengths obey caller budgets" {
  let limits = @wire.Limits::new(
    max_message_bytes=32,
    max_field_bytes=8,
    max_fields=1,
  )
  assert_true(
    try {
      @wire.decode_fields(b"\x08\x00\x10\x00", limits~) |> ignore
      false
    } catch {
      @wire.LimitExceeded(_) => true
      _ => false
    },
  )
  assert_true(
    try {
      @wire.decode_fields(b"\x0a\xff\xff\xff\xff\x0f", limits~) |> ignore
      false
    } catch {
      @wire.LimitExceeded(_) => true
      _ => false
    },
  )
}

///|
test "UTF-8 and value type mismatches produce typed errors" {
  let fields = @wire.decode_fields(b"\x0a\x01\xff\x10\x01")
  assert_true(
    try {
      fields[0].string() |> ignore
      false
    } catch {
      @wire.Malformed(_) => true
      _ => false
    },
  )
  assert_true(
    try {
      fields[1].bytes() |> ignore
      false
    } catch {
      @wire.Malformed(_) => true
      _ => false
    },
  )
  assert_true(
    try {
      fields[0].uint() |> ignore
      false
    } catch {
      @wire.Malformed(_) => true
      _ => false
    },
  )
}

///|
test "unknown fields preserve following fields and signed call IDs decode" {
  let fields = @wire.decode_fields(
    b"\xf8\x07\x01\x08\x05\x10\xff\xff\xff\xff\x0f",
  )
  assert_eq(fields[0].number, 127)
  assert_eq(fields[1].sint32(), -3)
  assert_eq(fields[2].sint32(), -2147483648)
}

///|
test "Unicode text is UTF-8 rather than UTF-16 bytes" {
  let encoder = @wire.Encoder::new()
  encoder.string(1, "目录/λ")
  let fields = @wire.decode_fields(encoder.finish())
  assert_eq(fields[0].string(), "目录/λ")
  assert_eq(fields[0].bytes().length(), 9)
}

///|
test "varints round trip at every bit boundary" {
  for bit in 0..<64 {
    let value = 1UL << bit
    let decoder = @wire.Decoder::new(@wire.encode_varint(value))
    assert_eq(decoder.varint(), value)
    assert_eq(decoder.remaining(), 0)
  }
}
