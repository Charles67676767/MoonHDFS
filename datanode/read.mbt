///|
#derive(Eq, @debug.Debug)
pub struct Block {
  pool_id : String
  block_id : UInt64
  generation_stamp : UInt64
  num_bytes : UInt64
}

///|
pub fn Block::new(
  pool_id : String,
  block_id : UInt64,
  generation_stamp : UInt64,
  num_bytes : UInt64,
) -> Block raise @wire.WireError {
  if pool_id.is_empty() {
    raise @wire.Malformed("empty block pool ID")
  }
  { pool_id, block_id, generation_stamp, num_bytes, }
}

///|
/// Block tokens are kept opaque and intentionally have no debug representation.
pub struct Token {
  identifier : Bytes
  password : Bytes
  kind : String
  service : String
}

///|
pub fn Token::new(
  identifier : Bytes,
  password : Bytes,
  kind : String,
  service : String,
) -> Token {
  { identifier, password, kind, service, }
}

///|
pub fn read_block_request(
  block : Block,
  token : Token,
  client_name : String,
  offset : UInt64,
  length : UInt64,
) -> Bytes raise @wire.WireError {
  if client_name.is_empty() {
    raise @wire.Malformed("empty DataNode client name")
  }
  if offset > block.num_bytes || length > block.num_bytes - offset {
    raise @wire.Malformed("read range exceeds block")
  }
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
  let client = @wire.Encoder::new()
  client.bytes(1, base.finish())
  client.string(2, client_name)
  let request = @wire.Encoder::new()
  request.bytes(1, client.finish())
  request.uint(2, offset)
  request.uint(3, length)
  request.boolean(4, true)
  b"\x00\x1c\x51" + @wire.delimit(request.finish())
}

///|
#derive(Eq, @debug.Debug)
pub struct PacketHeader {
  offset : UInt64
  sequence : UInt64
  last : Bool
  data_length : Int32
}

///|
#derive(Eq, @debug.Debug)
pub struct ReadPacket {
  header : PacketHeader
  data : Bytes
}

///|
pub fn decode_packet_header(
  bytes : BytesView,
) -> PacketHeader raise @wire.WireError {
  let decoder = @wire.Decoder::new(bytes)
  let mut seen = 0
  let mut offset = 0UL
  let mut sequence = 0UL
  let mut last = false
  let mut data_length = 0
  while decoder.next() is Some(field) {
    match (field.number, field.value) {
      (1, @wire.Fixed64(value)) => {
        offset = value
        seen = seen | 1
      }
      (2, @wire.Fixed64(value)) => {
        sequence = value
        seen = seen | 2
      }
      (3, _) => {
        last = field.boolean()
        seen = seen | 4
      }
      (4, @wire.Fixed32(value)) => {
        if value > 0x7fffffffU {
          raise @wire.Malformed("negative packet data length")
        }
        data_length = value.reinterpret_as_int()
        seen = seen | 8
      }
      (1 | 2 | 4, _) =>
        raise @wire.Malformed("packet fixed-width field has wrong wire type")
      _ => ()
    }
  }
  if seen != 15 {
    raise @wire.Malformed("missing packet header fields")
  }
  if offset > 0x7fffffffffffffffUL {
    raise @wire.Malformed("negative block offset")
  }
  if last && data_length != 0 {
    raise @wire.Malformed("terminal packet contains data")
  }
  { offset, sequence, last, data_length, }
}

///|
/// Parses one complete READ_BLOCK packet and validates every chunk checksum.
/// DataTransfer encryption and BlockOpResponse negotiation are separate layers.
pub fn decode_read_packet(
  packet : BytesView,
  bytes_per_checksum : Int32,
  kind : @checksum.Kind,
  limits~ : @wire.Limits = @wire.Limits::default(),
) -> ReadPacket raise {
  limits.check_message(packet.length())
  if packet.length() < 6 {
    raise @wire.Truncated
  }
  let payload_length = @wire.frame_length(packet[:4], limits~)
  let header_length = packet[4].to_int() * 256 + packet[5].to_int()
  if header_length == 0 {
    raise @wire.Malformed("empty packet header")
  }
  if header_length > packet.length() - 6 {
    raise @wire.Truncated
  }
  if payload_length < 4 ||
    payload_length.to_uint64() + header_length.to_uint64() + 2UL !=
    packet.length().to_uint64() {
    raise @wire.Malformed("packet length is inconsistent")
  }
  let header = decode_packet_header(packet[6:6 + header_length])
  if header.data_length > payload_length - 4 {
    raise @wire.Malformed("packet data exceeds payload")
  }
  let checksum_length = payload_length - 4 - header.data_length
  let start = 6 + header_length
  let data = packet[start + checksum_length:]
  @checksum.verify_chunks(
    data,
    packet[start:start + checksum_length],
    bytes_per_checksum,
    kind,
  )
  { header, data: data.to_owned(), }
}
