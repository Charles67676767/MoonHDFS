///|
pub fn permission(bits : UInt32) -> Bytes raise @wire.WireError {
  if bits > 0xfffU {
    raise @wire.Malformed("invalid permission bits")
  }
  let out = @wire.Encoder::new()
  out.uint(1, bits.to_uint64())
  out.finish()
}

///|
pub fn mkdir_request(
  path : String,
  recursive : Bool,
  mode : UInt32,
) -> Bytes raise @wire.WireError {
  validate_path(path)
  let out = @wire.Encoder::new()
  out.string(1, path)
  out.bytes(2, permission(mode))
  out.boolean(3, recursive)
  out.finish()
}

///|
pub fn rename_request(
  source : String,
  destination : String,
) -> Bytes raise @wire.WireError {
  validate_path(source)
  validate_path(destination)
  let out = @wire.Encoder::new()
  out.string(1, source)
  out.string(2, destination)
  out.boolean(3, false)
  out.finish()
}

///|
pub fn delete_request(
  path : String,
  recursive : Bool,
) -> Bytes raise @wire.WireError {
  validate_path(path)
  let out = @wire.Encoder::new()
  out.string(1, path)
  out.boolean(2, recursive)
  out.finish()
}

///|
pub fn boolean_result(data : BytesView) -> Bool raise @wire.WireError {
  let decoder = @wire.Decoder::new(data)
  let mut result = None
  while decoder.next() is Some(field) {
    if field.number == 1 {
      result = Some(field.boolean())
    }
  }
  guard result is Some(value) else {
    raise @wire.Malformed("missing operation result")
  }
  value
}

///|
pub fn extended_block(block : @datanode.Block) -> Bytes raise @wire.WireError {
  let out = @wire.Encoder::new()
  out.string(1, block.pool_id)
  out.uint(2, block.block_id)
  out.uint(3, block.generation_stamp)
  out.uint(4, block.num_bytes)
  out.finish()
}

///|
pub fn create_request(
  path : String,
  name : String,
  overwrite : Bool,
  replication : UInt32,
  block_size : UInt64,
  mode : UInt32,
) -> Bytes raise @wire.WireError {
  validate_path(path)
  if replication == 0U ||
    replication > 65535U ||
    block_size == 0UL ||
    block_size % 512UL != 0UL ||
    block_size > 0x7fffffffffffffffUL {
    raise @wire.Malformed("invalid file creation parameters")
  }
  let out = @wire.Encoder::new()
  out.string(1, path)
  out.bytes(2, permission(mode))
  out.string(3, name)
  out.uint(4, if overwrite { 3UL } else { 1UL })
  out.boolean(5, false)
  out.uint(6, replication.to_uint64())
  out.uint(7, block_size)
  out.finish()
}

///|
pub fn allocation_request(
  path : String,
  name : String,
  previous : @datanode.Block?,
  file_id : UInt64,
) -> Bytes raise @wire.WireError {
  validate_path(path)
  let out = @wire.Encoder::new()
  out.string(1, path)
  out.string(2, name)
  if previous is Some(block) {
    out.bytes(3, extended_block(block))
  }
  out.uint(5, file_id)
  out.finish()
}

///|
pub fn completion_request(
  path : String,
  name : String,
  last : @datanode.Block?,
  file_id : UInt64,
) -> Bytes raise @wire.WireError {
  validate_path(path)
  let out = @wire.Encoder::new()
  out.string(1, path)
  out.string(2, name)
  if last is Some(block) {
    out.bytes(3, extended_block(block))
  }
  out.uint(4, file_id)
  out.finish()
}

///|
pub fn allocated_block(data : BytesView) -> LocatedBlock raise {
  let decoder = @wire.Decoder::new(data)
  let mut result = None
  while decoder.next() is Some(field) {
    if field.number == 1 {
      result = Some(decode_located_block(field.bytes()))
    }
  }
  guard result is Some(block) else {
    raise @wire.Malformed("missing allocated block")
  }
  block
}
