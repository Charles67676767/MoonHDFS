///|
fn fixture_status() -> Bytes {
  b"\x08\x02\x12\x01a\x18\x03\x22\x03\x08\xa4\x03\x2a\x04hdfs\x32\x05users\x38\x01\x40\x02"
}

///|
test "file metadata decodes Hadoop schema golden bytes" {
  let status = @namenode.decode_file_status(fixture_status())
  assert_eq(status.file_type, @namenode.File)
  assert_eq(status.name_string(), "a")
  assert_eq(status.length, 3UL)
  assert_eq(status.permission, 420U)
  assert_eq(status.owner, "hdfs")
  assert_eq(status.group, "users")
  assert_eq(status.modification_time, 1UL)
  assert_eq(status.access_time, 2UL)
}

///|
test "metadata requests use the declared NameNode field numbers" {
  assert_eq(@namenode.file_info_request("/a"), b"\x0a\x02/a")
  assert_eq(
    @namenode.listing_request("/", start_after=b"a"),
    b"\x0a\x01/\x12\x01a\x18\x00",
  )
}

///|
test "missing paths are represented by absent optional response fields" {
  assert_eq(@namenode.decode_file_info(b""), None)
  assert_eq(@namenode.decode_listing(b""), None)
}

///|
test "required fields and file type are validated" {
  assert_true(
    try {
      @namenode.decode_file_status(b"\x08\x02") |> ignore
      false
    } catch {
      @wire.Malformed(_) => true
      _ => false
    },
  )
  assert_true(
    try {
      @namenode.decode_file_status(b"\x08\x04") |> ignore
      false
    } catch {
      @wire.Malformed(_) => true
      _ => false
    },
  )
}

///|
test "directory pagination preserves raw last-name continuation" {
  let page = @wire.Encoder::new()
  page.bytes(1, fixture_status())
  page.uint(2, 4UL)
  let envelope = @wire.Encoder::new()
  envelope.bytes(1, page.finish())
  let decoded = @namenode.decode_listing(envelope.finish()).unwrap()
  assert_eq(decoded.entries.length(), 1)
  assert_eq(decoded.remaining, 4U)
  assert_eq(decoded.next_start_after, Some(b"a"))
  assert_true(
    try {
      @namenode.decode_listing(b"\x0a\x02\x10\x01") |> ignore
      false
    } catch {
      @wire.Malformed(_) => true
      _ => false
    },
  )
}

///|
test "unknown extension fields do not discard known metadata" {
  let extended = fixture_status() + b"\xa0\x06\x01"
  assert_eq(
    @namenode.decode_file_status(extended),
    @namenode.decode_file_status(fixture_status()),
  )
}

///|
test "relative and control-containing paths are refused" {
  for path in ["relative", "", "/a\u0000b", "/a\nb"] {
    assert_true(
      try {
        @namenode.file_info_request(path) |> ignore
        false
      } catch {
        @wire.Malformed(_) => true
        _ => false
      },
    )
  }
}
