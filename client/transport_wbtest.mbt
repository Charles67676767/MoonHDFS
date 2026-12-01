///|
async test "native TCP request handles fragmented response headers and payloads" {
  let server = @socket.TcpServer(
    @socket.Addr(@socket.IpAddr::v4(0x7f000001U), 0),
  )
  defer server.close()
  let uri = "hdfs://127.0.0.1:\{server.local_addr().port}/"
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let peer = server.accept()
        defer peer.close()
        assert_eq(peer.read_exactly(7), b"hrpc\x09\x00\x00")
        let context_size = @wire.frame_length(peer.read_exactly(4))
        peer.read_exactly(context_size) |> ignore
        let request_size = @wire.frame_length(peer.read_exactly(4))
        let request = @wire.Decoder::new(peer.read_exactly(request_size))
        let header = @wire.decode_fields(request.delimited())
        assert_eq(header[2].sint32(), 0)
        assert_eq(
          @wire.decode_fields(request.delimited())[0].string(),
          "getFileInfo",
        )
        assert_eq(request.delimited(), b"\x0a\x01/")
        let response = @wire.frame(b"\x04\x08\x00\x10\x00\x00")
        for byte in response {
          peer.write(Bytes::from_array([byte]))
          @async.pause()
        }
      })
      let client = Client::connect(
        uri,
        "hdfs",
        client_id=Some(b"0123456789abcdef"),
      )
      defer client.close()
      assert_eq(client.stat("/"), None)
      client.close()
      client.close()
      assert_true(
        try {
          client.stat("/") |> ignore
          false
        } catch {
          Closed => true
          _ => false
        },
      )
    })
  })
}

///|
async test "oversized server frame closes the connection before payload allocation" {
  let server = @socket.TcpServer(
    @socket.Addr(@socket.IpAddr::v4(0x7f000001U), 0),
  )
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let peer = server.accept()
        defer peer.close()
        peer.read_exactly(7) |> ignore
        peer.read_exactly(@wire.frame_length(peer.read_exactly(4))) |> ignore
        peer.read_exactly(@wire.frame_length(peer.read_exactly(4))) |> ignore
        peer.write(b"\x7f\xff\xff\xff")
      })
      let client = Client::connect(
        "hdfs://127.0.0.1:\{server.local_addr().port}/",
        "hdfs",
      )
      defer client.close()
      assert_true(
        try {
          client.stat("/") |> ignore
          false
        } catch {
          @wire.LimitExceeded(_) => true
          _ => false
        },
      )
      assert_true(
        try {
          client.stat("/") |> ignore
          false
        } catch {
          Closed => true
          _ => false
        },
      )
    })
  })
}
