///|
test "RPC frame length uses network byte order" {
  assert_eq(@wire.frame(b"abc"), b"\x00\x00\x00\x03abc")
  assert_eq(@wire.frame_length(b"\x00\x00\x01\x00"), 256)
}

///|
test "incremental decoder handles every fragmentation boundary" {
  let data = @wire.frame(b"hello") + @wire.frame(b"world")
  for split in 0..<=data.length() {
    let decoder = @wire.FrameDecoder::new()
    let frames = decoder.feed(data[:split])
    frames.append(decoder.feed(data[split:]))
    decoder.finish()
    assert_eq(frames, [b"hello", b"world"])
  }
}

///|
test "one-byte feeds and empty frames are supported" {
  let decoder = @wire.FrameDecoder::new()
  let frames = []
  for byte in @wire.frame(b"") + @wire.frame(b"abc") {
    frames.append(decoder.feed(Bytes::from_array([byte])))
  }
  decoder.finish()
  assert_eq(frames, [b"", b"abc"])
}

///|
test "EOF rejects incomplete length and incomplete payload" {
  for data in [b"\x00", b"\x00\x00\x00\x03ab"] {
    let decoder = @wire.FrameDecoder::new()
    decoder.feed(data) |> ignore
    assert_true(
      try {
        decoder.finish()
        false
      } catch {
        @wire.Truncated => true
        _ => false
      },
    )
  }
}

///|
test "excessive frame length is rejected before buffering its payload" {
  let decoder = @wire.FrameDecoder::new(
    limits=@wire.Limits::new(max_message_bytes=8, max_field_bytes=4),
  )
  assert_true(
    try {
      decoder.feed(b"\x80\x00\x00\x00") |> ignore
      false
    } catch {
      @wire.LimitExceeded(_) => true
      _ => false
    },
  )
  assert_true(
    try {
      decoder.feed(b"abc") |> ignore
      false
    } catch {
      @wire.Malformed(_) => true
      _ => false
    },
  )
}
