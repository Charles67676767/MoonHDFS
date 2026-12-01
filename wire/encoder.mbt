///|
/// A bounded Protobuf encoder for the scalar wire types used by Hadoop.
pub struct Encoder {
  data : Array[Byte]
  limits : Limits
  mut fields : Int32
}

///|
pub fn Encoder::new() -> Encoder {
  Encoder::with_limits(Limits::default())
}

///|
pub fn Encoder::with_limits(limits : Limits) -> Encoder {
  { data: [], limits, fields: 0, }
}

///|
fn varint_size(value : UInt64) -> Int32 {
  let mut value = value
  let mut size = 1
  while value >= 128UL {
    value = value >> 7
    size += 1
  }
  size
}

///|
fn push_varint(out : Array[Byte], value : UInt64) -> Unit {
  let mut value = value
  while value >= 128UL {
    out.push(((value & 127UL) | 128UL).to_byte())
    value = value >> 7
  }
  out.push(value.to_byte())
}

///|
pub fn encode_varint(value : UInt64) -> Bytes {
  let out = []
  push_varint(out, value)
  Bytes::from_array(out)
}

///|
fn Encoder::start(
  self : Encoder,
  field : Int32,
  kind : Int32,
  size : Int32,
) -> Unit raise WireError {
  if field <= 0 || field > 0x1fffffff {
    raise Malformed("invalid protobuf field number")
  }
  if self.fields >= self.limits.max_fields {
    raise LimitExceeded("field count")
  }
  let key = (field.to_uint64() << 3) | kind.to_uint64()
  let overhead = varint_size(key)
  if size < 0 ||
    size > self.limits.max_message_bytes - overhead ||
    self.data.length() > self.limits.max_message_bytes - overhead - size {
    raise LimitExceeded("encoded message length")
  }
  push_varint(self.data, key)
  self.fields += 1
}

///|
pub fn Encoder::uint(
  self : Encoder,
  field : Int32,
  value : UInt64,
) -> Unit raise WireError {
  self.start(field, 0, varint_size(value))
  push_varint(self.data, value)
}

///|
pub fn Encoder::sint32(
  self : Encoder,
  field : Int32,
  value : Int32,
) -> Unit raise WireError {
  self.uint(
    field,
    ((value << 1) ^ (value >> 31)).reinterpret_as_uint().to_uint64(),
  )
}

///|
pub fn Encoder::boolean(
  self : Encoder,
  field : Int32,
  value : Bool,
) -> Unit raise WireError {
  self.uint(field, if value { 1UL } else { 0UL })
}

///|
pub fn Encoder::fixed32(
  self : Encoder,
  field : Int32,
  value : UInt32,
) -> Unit raise WireError {
  self.start(field, 5, 4)
  for shift in [0, 8, 16, 24] {
    self.data.push((value >> shift).to_byte())
  }
}

///|
pub fn Encoder::fixed64(
  self : Encoder,
  field : Int32,
  value : UInt64,
) -> Unit raise WireError {
  self.start(field, 1, 8)
  for shift in [0, 8, 16, 24, 32, 40, 48, 56] {
    self.data.push((value >> shift).to_byte())
  }
}

///|
pub fn Encoder::bytes(
  self : Encoder,
  field : Int32,
  value : BytesView,
) -> Unit raise WireError {
  if value.length() > self.limits.max_field_bytes {
    raise LimitExceeded("field length")
  }
  self.start(field, 2, varint_size(value.length().to_uint64()) + value.length())
  push_varint(self.data, value.length().to_uint64())
  for byte in value {
    self.data.push(byte)
  }
}

///|
pub fn Encoder::string(
  self : Encoder,
  field : Int32,
  value : String,
) -> Unit raise WireError {
  self.bytes(field, @utf8.encode(value))
}

///|
/// Returns an owned snapshot; later writes cannot mutate a previously returned value.
pub fn Encoder::finish(self : Encoder) -> Bytes {
  Bytes::from_array(self.data)
}

///|
pub fn delimit(
  payload : BytesView,
  limits~ : Limits = Limits::default(),
) -> Bytes raise WireError {
  limits.check_message(payload.length())
  let out = []
  push_varint(out, payload.length().to_uint64())
  for byte in payload {
    out.push(byte)
  }
  Bytes::from_array(out)
}
