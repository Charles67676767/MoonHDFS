///|
test "IEEE and Castagnoli published check vectors" {
  assert_eq(@checksum.crc32(b"123456789", @checksum.Ieee), 0xcbf43926U)
  assert_eq(@checksum.crc32(b"123456789", @checksum.Castagnoli), 0xe3069283U)
  assert_eq(@checksum.crc32(b"", @checksum.Ieee), 0U)
  assert_eq(@checksum.crc32(b"", @checksum.Castagnoli), 0U)
}

///|
test "streamed CRC equals one-shot CRC at every split" {
  let data = b"123456789"
  for split in 0..<=data.length() {
    let crc = @checksum.Crc32::new(@checksum.Castagnoli)
    crc.update(data[:split])
    crc.update(data[split:])
    assert_eq(crc.finish(), 0xe3069283U)
  }
}

///|
test "Hadoop chunk checksum words use big endian order" {
  @checksum.verify_chunks(
    b"123456789",
    b"\xe3\x06\x92\x83",
    512,
    @checksum.Castagnoli,
  )
  @checksum.verify_chunks(b"123456789", b"\xcb\xf4\x39\x26", 9, @checksum.Ieee)
  @checksum.verify_chunks(b"", b"", 512, @checksum.Castagnoli)
  assert_true(
    try {
      @checksum.verify_chunks(
        b"123456789",
        b"\x83\x92\x06\xe3",
        512,
        @checksum.Castagnoli,
      )
      false
    } catch {
      @checksum.Mismatch(chunk~, expected~, actual~) =>
        chunk == 0 && expected == 0x839206e3U && actual == 0xe3069283U
      _ => false
    },
  )
}

///|
test "invalid checksum dimensions are rejected" {
  assert_true(
    try {
      @checksum.verify_chunks(b"a", b"", 512, @checksum.Ieee)
      false
    } catch {
      @wire.Malformed(_) => true
      _ => false
    },
  )
  assert_true(
    try {
      @checksum.verify_chunks(b"", b"", 0, @checksum.Ieee)
      false
    } catch {
      @wire.Malformed(_) => true
      _ => false
    },
  )
}
