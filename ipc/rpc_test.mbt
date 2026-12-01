///|
test "SIMPLE connection setup has IPC v9 preamble and negative context call ID" {
  let setup = @ipc.connection_context("hdfs", b"0123456789abcdef")
  assert_eq(setup[:7].to_owned(), b"hrpc\x09\x00\x00")
  assert_eq(@wire.frame_length(setup[7:11]), setup.length() - 11)
  let cursor = @wire.Decoder::new(setup[11:])
  let fields = @wire.decode_fields(cursor.delimited())
  assert_eq(fields[0].uint(), 2UL)
  assert_eq(fields[2].sint32(), -3)
  assert_eq(fields[3].bytes(), b"0123456789abcdef")
  assert_eq(fields[4].sint32(), -1)
  let context = @wire.decode_fields(cursor.delimited())
  assert_eq(context[0].number, 2)
  assert_eq(
    context[1].string(),
    "org.apache.hadoop.hdfs.protocol.ClientProtocol",
  )
  assert_eq(cursor.remaining(), 0)
}

///|
test "NameNode request has three delimited protobuf messages" {
  let request = @ipc.encode_request(
    7, b"0123456789abcdef", "getFileInfo", b"\x0a\x01/",
  )
  assert_eq(@wire.frame_length(request[:4]), request.length() - 4)
  let cursor = @wire.Decoder::new(request[4:])
  assert_eq(@wire.decode_fields(cursor.delimited())[2].sint32(), 7)
  let rpc_method = @wire.decode_fields(cursor.delimited())
  assert_eq(rpc_method[0].string(), "getFileInfo")
  assert_eq(rpc_method[2].uint(), 1UL)
  assert_eq(cursor.delimited(), b"\x0a\x01/")
  assert_eq(cursor.remaining(), 0)
}

///|
test "success response golden vector yields only the response body" {
  assert_eq(@ipc.decode_response(b"\x04\x08\x07\x10\x00\x03abc", 7), b"abc")
}

///|
test "remote errors retain exception class message and fatal status" {
  let header = @wire.Encoder::new()
  header.uint(1, 2UL)
  header.uint(2, 2UL)
  header.string(4, "AccessControlException")
  header.string(5, "denied")
  let result = try {
    @ipc.decode_response(@wire.delimit(header.finish()), 2) |> ignore
    false
  } catch {
    @ipc.Remote(name, message, fatal~) =>
      name == "AccessControlException" && message == "denied" && fatal
    _ => false
  }
  assert_true(result)
}

///|
test "bad response envelopes are rejected" {
  for
    payload in [
      b"\x04\x08\x07\x10\x00\x00x", b"\x04\x08\x07\x10\x03", b"\x02\x08\x07", b"\x00",
    ] {
    assert_true(
      try {
        @ipc.decode_response(payload, 7) |> ignore
        false
      } catch {
        @wire.Malformed(_) => true
        _ => false
      },
    )
  }
  assert_true(
    try {
      @ipc.decode_response(b"\x04\x08\x07\x10\x00\x00", 8) |> ignore
      false
    } catch {
      @wire.Malformed(_) => true
      _ => false
    },
  )
}

///|
test "invalid outbound identities are rejected" {
  assert_true(
    try {
      @ipc.connection_context("hdfs", b"short") |> ignore
      false
    } catch {
      @wire.Malformed(_) => true
      _ => false
    },
  )
  assert_true(
    try {
      @ipc.connection_context("", b"0123456789abcdef") |> ignore
      false
    } catch {
      @wire.Malformed(_) => true
      _ => false
    },
  )
  assert_true(
    try {
      @ipc.encode_request(-1, b"0123456789abcdef", "stat", b"") |> ignore
      false
    } catch {
      @wire.Malformed(_) => true
      _ => false
    },
  )
}
