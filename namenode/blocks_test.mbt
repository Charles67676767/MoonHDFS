///|
fn located_fixture(
  offset : UInt64,
  port~ : UInt64 = 9866UL,
) -> Bytes raise @wire.WireError {
  let block = @wire.Encoder::new()
  block.string(1, "BP-test")
  block.uint(2, 9007199254740993UL)
  block.uint(3, 9007199254740995UL)
  block.uint(4, 1024UL)
  let token = @wire.Encoder::new()
  token.bytes(1, b"opaque-id")
  token.bytes(2, b"opaque-password")
  token.string(3, "HDFS_BLOCK_TOKEN")
  token.string(4, "")
  let node = @wire.Encoder::new()
  node.string(1, "127.0.0.1")
  node.string(2, "localhost")
  node.string(3, "dn-test")
  node.uint(4, port)
  node.uint(5, 0UL)
  node.uint(6, 0UL)
  let info = @wire.Encoder::new()
  info.bytes(1, node.finish())
  let out = @wire.Encoder::new()
  out.bytes(1, block.finish())
  out.uint(2, offset)
  out.bytes(3, info.finish())
  out.boolean(4, false)
  out.bytes(5, token.finish())
  out.finish()
}

///|
fn locations_fixture(
  blocks : Array[Bytes],
  length : UInt64,
) -> Bytes raise @wire.WireError {
  let out = @wire.Encoder::new()
  out.uint(1, length)
  for block in blocks {
    out.bytes(2, block)
  }
  out.boolean(3, false)
  out.boolean(5, true)
  let response = @wire.Encoder::new()
  response.bytes(1, out.finish())
  response.finish()
}

///|
test "block metadata preserves large block identities and file positions" {
  let position = 9007199254740993UL
  let locations = @namenode.decode_block_locations(
    locations_fixture([located_fixture(position)], position + 1024UL),
  ).unwrap()
  let block = locations.blocks[0]
  assert_eq(block.offset, position)
  assert_eq(block.block.block_id, 9007199254740993UL)
  assert_eq(block.block.generation_stamp, 9007199254740995UL)
  assert_eq(block.replicas[0].port, 9866U.to_uint16())
  assert_eq(block.token.identifier, b"opaque-id")
  assert_eq(locations.file_length, position + 1024UL)
}

///|
test "block request encodes explicit range and rejects overflow" {
  assert_eq(
    @namenode.block_locations_request("/a", 1UL, 2UL),
    b"\x0a\x02/a\x10\x01\x18\x02",
  )
  assert_true(
    try {
      @namenode.block_locations_request("/a", 0x7fffffffffffffffUL, 1UL)
      |> ignore
      false
    } catch {
      @wire.Malformed(_) => true
      _ => false
    },
  )
}

///|
test "overlap and malformed replica ports are rejected" {
  for
    response in [
      locations_fixture([located_fixture(0UL), located_fixture(512UL)], 2048UL),
      locations_fixture([located_fixture(0UL, port=65536UL)], 1024UL),
      locations_fixture([located_fixture(0UL)], 1023UL),
    ] {
    assert_true(
      try {
        @namenode.decode_block_locations(response) |> ignore
        false
      } catch {
        @wire.Malformed(_) => true
        _ => false
      },
    )
  }
}

///|
test "missing block and envelope fields are rejected" {
  for response in [b"\x0a\x00", locations_fixture([b""], 0UL)] {
    assert_true(
      try {
        @namenode.decode_block_locations(response) |> ignore
        false
      } catch {
        @wire.Malformed(_) => true
        _ => false
      },
    )
  }
  assert_true(@namenode.decode_block_locations(b"") is None)
}

///|
test "encrypted and erasure-coded metadata are explicit unsupported errors" {
  for field in [6, 7] {
    let inner = @wire.Encoder::new()
    inner.bytes(field, b"")
    let outer = @wire.Encoder::new()
    outer.bytes(1, inner.finish())
    assert_true(
      try {
        @namenode.decode_block_locations(outer.finish()) |> ignore
        false
      } catch {
        @namenode.Unsupported(_) => true
        _ => false
      },
    )
  }
}

///|
test "ordered blocks and empty files decode without fabricated locations" {
  let result = @namenode.decode_block_locations(
    locations_fixture([located_fixture(0UL), located_fixture(1024UL)], 2048UL),
  ).unwrap()
  assert_eq(result.blocks.length(), 2)
  assert_eq(result.blocks[1].offset, 1024UL)
  assert_eq(
    @namenode.decode_block_locations(locations_fixture([], 0UL)).unwrap().blocks.length(),
    0,
  )
}
