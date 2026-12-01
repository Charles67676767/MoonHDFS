///|
#derive(Eq, @debug.Debug)
pub(all) suberror DataNodeError {
  Remote(UInt32, String)
  UnsupportedChecksum(UInt32)
}

///|
#derive(Eq, @debug.Debug)
pub struct ReadInfo {
  kind : @checksum.Kind
  bytes_per_checksum : Int32
  chunk_offset : UInt64
}

///|
pub fn decode_read_response(
  data : BytesView,
  requested_offset : UInt64,
  limits~ : @wire.Limits = @wire.Limits::default(),
) -> ReadInfo raise {
  let outer = @wire.Decoder::new(data, limits~)
  let mut status = None
  let mut message = ""
  let mut info = None
  while outer.next() is Some(field) {
    match field.number {
      1 => status = Some(field.uint32())
      4 => info = Some(field.bytes())
      5 => message = field.string()
      _ => ()
    }
  }
  guard status is Some(status) else {
    raise @wire.Malformed("missing DataNode response status")
  }
  if status != 0U {
    raise Remote(status, message)
  }
  guard info is Some(info) else {
    raise @wire.Malformed("missing read checksum negotiation")
  }
  let decoder = @wire.Decoder::new(info, limits~)
  let mut checksum = None
  let mut chunk_offset = None
  while decoder.next() is Some(field) {
    match field.number {
      1 => checksum = Some(field.bytes())
      2 => chunk_offset = Some(field.uint())
      _ => ()
    }
  }
  guard checksum is Some(checksum) && chunk_offset is Some(chunk_offset) else {
    raise @wire.Malformed("incomplete checksum negotiation")
  }
  let decoder = @wire.Decoder::new(checksum, limits~)
  let mut kind = None
  let mut bytes_per_checksum = None
  while decoder.next() is Some(field) {
    match field.number {
      1 => kind = Some(field.uint32())
      2 => bytes_per_checksum = Some(field.uint32())
      _ => ()
    }
  }
  guard kind is Some(kind) && bytes_per_checksum is Some(size) else {
    raise @wire.Malformed("missing checksum parameters")
  }
  let kind = match kind {
    1U => @checksum.Ieee
    2U => @checksum.Castagnoli
    other => raise UnsupportedChecksum(other)
  }
  if size == 0U || size.to_uint64() > limits.max_message_bytes.to_uint64() {
    raise @wire.Malformed("invalid checksum chunk size")
  }
  if chunk_offset != requested_offset - requested_offset % size.to_uint64() {
    raise @wire.Malformed("DataNode returned incorrect first chunk offset")
  }
  { kind, bytes_per_checksum: size.reinterpret_as_int(), chunk_offset, }
}

///|
/// Delimited ClientReadStatusProto(CHECKSUM_OK), sent only after the final packet.
pub fn read_status() -> Bytes {
  b"\x02\x08\x06"
}
