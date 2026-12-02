///|
pub fn write_block_request(
  block : Block,
  token : Token,
  name : String,
  targets : Array[Bytes],
  kind : @checksum.Kind,
) -> Bytes raise @wire.WireError {
  let b = @wire.Encoder::new()
  b.string(1, block.pool_id)
  b.uint(2, block.block_id)
  b.uint(3, block.generation_stamp)
  b.uint(4, block.num_bytes)
  let t = @wire.Encoder::new()
  t.bytes(1, token.identifier)
  t.bytes(2, token.password)
  t.string(3, token.kind)
  t.string(4, token.service)
  let base = @wire.Encoder::new()
  base.bytes(1, b.finish())
  base.bytes(2, t.finish())
  let header = @wire.Encoder::new()
  header.bytes(1, base.finish())
  header.string(2, name)
  let checksum = @wire.Encoder::new()
  checksum.uint(1, if kind == @checksum.Ieee { 1UL } else { 2UL })
  checksum.uint(2, 512UL)
  let out = @wire.Encoder::new()
  out.bytes(1, header.finish())
  for target in targets {
    out.bytes(2, target)
  }
  out.uint(4, 6UL)
  out.uint(5, targets.length().to_uint64() + 1UL)
  out.uint(6, 0UL)
  out.uint(7, 0UL)
  out.uint(8, block.generation_stamp)
  out.bytes(9, checksum.finish())
  b"\x00\x1c\x50" + @wire.delimit(out.finish())
}

///|
pub fn check_write_response(data : BytesView) -> Unit raise {
  let decoder = @wire.Decoder::new(data)
  let mut status = None
  let mut message = ""
  while decoder.next() is Some(field) {
    match field.number {
      1 => status = Some(field.uint32())
      5 => message = field.string()
      _ => ()
    }
  }
  guard status is Some(status) else {
    raise @wire.Malformed("missing pipeline response")
  }
  if status != 0U {
    raise Remote(status, message)
  }
}

///|
pub fn write_packet(
  data : BytesView,
  offset : UInt64,
  sequence : UInt64,
  last : Bool,
  kind : @checksum.Kind,
) -> Bytes raise @wire.WireError {
  if offset > 0x7fffffffffffffffUL ||
    sequence > 0x7fffffffffffffffUL ||
    data.length() > 65536 ||
    (last && !data.is_empty()) {
    raise @wire.Malformed("invalid write packet")
  }
  let header = @wire.Encoder::new()
  header.fixed64(1, offset)
  header.fixed64(2, sequence)
  header.boolean(3, last)
  header.fixed32(4, data.length().reinterpret_as_uint())
  let checksums : Array[Byte] = []
  let mut pos = 0
  while pos < data.length() {
    let end = if data.length() - pos < 512 { data.length() } else { pos + 512 }
    let crc = @checksum.crc32(data[pos:end], kind)
    for shift in [24, 16, 8, 0] {
      checksums.push((crc >> shift).to_byte())
    }
    pos = end
  }
  let payload = checksums.length() + data.length() + 4
  let encoded = header.finish()
  let prefix = Bytes::from_array([
    (payload >> 24).to_byte(),
    (payload >> 16).to_byte(),
    (payload >> 8).to_byte(),
    payload.to_byte(),
    (encoded.length() >> 8).to_byte(),
    encoded.length().to_byte(),
  ])
  prefix + encoded + Bytes::from_array(checksums) + data.to_owned()
}

///|
pub fn check_pipeline_ack(
  data : BytesView,
  expected_sequence : UInt64,
  replicas : Int32,
) -> Unit raise {
  let decoder = @wire.Decoder::new(data)
  let mut sequence = None
  let replies = []
  while decoder.next() is Some(field) {
    match field.number {
      1 => sequence = Some(field.uint())
      2 =>
        match field.value {
          @wire.Varint(value) => replies.push(value)
          @wire.Blob(bytes) => {
            let packed = @wire.Decoder::new(bytes)
            while packed.remaining() > 0 {
              replies.push(packed.varint())
            }
          }
          _ => raise @wire.Malformed("invalid pipeline reply")
        }
      _ => ()
    }
  }
  if sequence != Some(expected_sequence << 1) || replies.length() != replicas {
    raise @wire.Malformed(
      "pipeline acknowledgement sequence or replica count mismatch",
    )
  }
  for status in replies {
    if status != 0UL {
      raise Remote(status.to_uint(), "pipeline rejected packet")
    }
  }
}
