///|
#derive(Eq, @debug.Debug)
pub(all) suberror LocationError {
  Unsupported(String)
}

///|
#derive(Eq, @debug.Debug)
pub struct Replica {
  ip_addr : String
  host : String
  uuid : String
  port : UInt16
  encoded : Bytes
}

///|
/// Tokens deliberately have no Debug representation.
pub struct LocatedBlock {
  block : @datanode.Block
  offset : UInt64
  replicas : Array[Replica]
  corrupt : Bool
  token : @datanode.Token
}

///|
pub struct LocatedBlocks {
  file_length : UInt64
  blocks : Array[LocatedBlock]
  under_construction : Bool
  last_block_complete : Bool
}

///|
pub fn block_locations_request(
  path : String,
  offset : UInt64,
  length : UInt64,
) -> Bytes raise @wire.WireError {
  validate_path(path)
  if offset > 0x7fffffffffffffffUL || length > 0x7fffffffffffffffUL - offset {
    raise @wire.Malformed("block location range exceeds signed 64-bit bounds")
  }
  let out = @wire.Encoder::new()
  out.string(1, path)
  out.uint(2, offset)
  out.uint(3, length)
  out.finish()
}

///|
fn decode_replica(data : Bytes, limits : @wire.Limits) -> Replica raise {
  let outer = @wire.Decoder::new(data, limits~)
  let mut id = None
  while outer.next() is Some(field) {
    if field.number == 1 {
      id = Some(field.bytes())
    }
  }
  guard id is Some(id) else {
    raise @wire.Malformed("missing DataNode identity")
  }
  let decoder = @wire.Decoder::new(id, limits~)
  let mut seen = 0
  let mut ip_addr = ""
  let mut host = ""
  let mut uuid = ""
  let mut port = 0U
  while decoder.next() is Some(field) {
    match field.number {
      1 => {
        ip_addr = field.string()
        seen = seen | 1
      }
      2 => {
        host = field.string()
        seen = seen | 2
      }
      3 => {
        uuid = field.string()
        seen = seen | 4
      }
      4 => {
        port = field.uint32()
        seen = seen | 8
      }
      5 => {
        field.uint32() |> ignore
        seen = seen | 16
      }
      6 => {
        field.uint32() |> ignore
        seen = seen | 32
      }
      _ => ()
    }
  }
  if seen != 63 || ip_addr.is_empty() || port == 0U || port > 65535U {
    raise @wire.Malformed("invalid or incomplete DataNode identity")
  }
  { ip_addr, host, uuid, port: port.to_uint16(), encoded: data, }
}

///|
fn decode_block(data : Bytes, limits : @wire.Limits) -> @datanode.Block raise {
  let decoder = @wire.Decoder::new(data, limits~)
  let mut seen = 0
  let mut pool = ""
  let mut id = 0UL
  let mut generation = 0UL
  let mut length = 0UL
  while decoder.next() is Some(field) {
    match field.number {
      1 => {
        pool = field.string()
        seen = seen | 1
      }
      2 => {
        id = field.uint()
        seen = seen | 2
      }
      3 => {
        generation = field.uint()
        seen = seen | 4
      }
      4 => length = field.uint()
      _ => ()
    }
  }
  if seen != 7 || length > 0x7fffffffffffffffUL {
    raise @wire.Malformed("invalid or incomplete extended block")
  }
  @datanode.Block::new(pool, id, generation, length)
}

///|
fn decode_token(data : Bytes, limits : @wire.Limits) -> @datanode.Token raise {
  let decoder = @wire.Decoder::new(data, limits~)
  let mut seen = 0
  let mut identifier = b""
  let mut password = b""
  let mut kind = ""
  let mut service = ""
  while decoder.next() is Some(field) {
    match field.number {
      1 => {
        identifier = field.bytes()
        seen = seen | 1
      }
      2 => {
        password = field.bytes()
        seen = seen | 2
      }
      3 => {
        kind = field.string()
        seen = seen | 4
      }
      4 => {
        service = field.string()
        seen = seen | 8
      }
      _ => ()
    }
  }
  if seen != 15 {
    raise @wire.Malformed("incomplete block access token")
  }
  @datanode.Token::new(identifier, password, kind, service)
}

///|
pub fn decode_located_block(
  data : BytesView,
  limits~ : @wire.Limits = @wire.Limits::default(),
) -> LocatedBlock raise {
  let decoder = @wire.Decoder::new(data, limits~)
  let mut block = None
  let mut token = None
  let mut offset = None
  let mut corrupt = None
  let replicas = []
  while decoder.next() is Some(field) {
    match field.number {
      1 => block = Some(decode_block(field.bytes(), limits))
      2 => offset = Some(field.uint())
      3 => replicas.push(decode_replica(field.bytes(), limits))
      4 => corrupt = Some(field.boolean())
      5 => token = Some(decode_token(field.bytes(), limits))
      9 | 10 => raise Unsupported("erasure-coded blocks")
      _ => ()
    }
  }
  guard block is Some(block) &&
    token is Some(token) &&
    offset is Some(offset) &&
    corrupt is Some(corrupt) else {
    raise @wire.Malformed("missing located block fields")
  }
  if offset > 0x7fffffffffffffffUL ||
    block.num_bytes > 0x7fffffffffffffffUL - offset {
    raise @wire.Malformed("block end offset overflows")
  }
  { block, offset, replicas, corrupt, token, }
}

///|
fn decode_locations(data : Bytes, limits : @wire.Limits) -> LocatedBlocks raise {
  let decoder = @wire.Decoder::new(data, limits~)
  let mut file_length = None
  let mut under_construction = None
  let mut last_block_complete = None
  let blocks = []
  let mut previous_end = 0UL
  while decoder.next() is Some(field) {
    match field.number {
      1 => file_length = Some(field.uint())
      2 => {
        let block = decode_located_block(field.bytes(), limits~)
        if !blocks.is_empty() && block.offset < previous_end {
          raise @wire.Malformed("unordered or overlapping located blocks")
        }
        previous_end = block.offset + block.block.num_bytes
        blocks.push(block)
      }
      3 => under_construction = Some(field.boolean())
      5 => last_block_complete = Some(field.boolean())
      6 => raise Unsupported("encrypted files")
      7 => raise Unsupported("erasure-coded files")
      _ => ()
    }
  }
  guard file_length is Some(file_length) &&
    under_construction is Some(under_construction) &&
    last_block_complete is Some(last_block_complete) else {
    raise @wire.Malformed("missing located blocks fields")
  }
  if file_length > 0x7fffffffffffffffUL || previous_end > file_length {
    raise @wire.Malformed("block extent exceeds file length")
  }
  { file_length, blocks, under_construction, last_block_complete, }
}

///|
pub fn decode_block_locations(
  data : BytesView,
  limits~ : @wire.Limits = @wire.Limits::default(),
) -> LocatedBlocks? raise {
  let decoder = @wire.Decoder::new(data, limits~)
  let mut result = None
  while decoder.next() is Some(field) {
    if field.number == 1 {
      result = Some(decode_locations(field.bytes(), limits))
    }
  }
  result
}
