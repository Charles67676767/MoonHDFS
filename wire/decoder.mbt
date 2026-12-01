///|
#derive(Eq, @debug.Debug)
pub(all) enum Value {
  Varint(UInt64)
  Fixed64(UInt64)
  Blob(Bytes)
  Fixed32(UInt32)
}

///|
#derive(Eq, @debug.Debug)
pub struct Field {
  number : Int32
  value : Value
}

///|
pub fn Field::uint(self : Field) -> UInt64 raise WireError {
  match self.value {
    Varint(value) => value
    _ => raise Malformed("expected varint field")
  }
}

///|
pub fn Field::uint32(self : Field) -> UInt32 raise WireError {
  let value = self.uint()
  if value > 0xffffffffUL {
    raise Malformed("uint32 overflow")
  }
  value.to_uint()
}

///|
pub fn Field::sint32(self : Field) -> Int32 raise WireError {
  let value = self.uint32()
  (value >> 1).reinterpret_as_int() ^ -(value & 1U).reinterpret_as_int()
}

///|
pub fn Field::boolean(self : Field) -> Bool raise WireError {
  self.uint() != 0UL
}

///|
pub fn Field::bytes(self : Field) -> Bytes raise WireError {
  match self.value {
    Blob(value) => value
    _ => raise Malformed("expected length-delimited field")
  }
}

///|
pub fn Field::string(self : Field) -> String raise WireError {
  @utf8.decode(self.bytes()) catch {
    _ => raise Malformed("invalid UTF-8 string")
  }
}

///|
pub struct Decoder {
  data : Bytes
  limits : Limits
  mut position : Int32
  mut fields : Int32
}

///|
pub fn Decoder::new(
  data : BytesView,
  limits~ : Limits = Limits::default(),
) -> Decoder raise WireError {
  limits.check_message(data.length())
  { data: data.to_owned(), limits, position: 0, fields: 0, }
}

///|
pub fn Decoder::remaining(self : Decoder) -> Int32 {
  self.data.length() - self.position
}

///|
pub fn Decoder::varint(self : Decoder) -> UInt64 raise WireError {
  let mut value = 0UL
  for i in 0..<10 {
    if self.remaining() == 0 {
      raise Truncated
    }
    let byte = self.data[self.position].to_uint64()
    self.position += 1
    if i == 9 && byte > 1UL {
      raise Malformed("varint overflow")
    }
    value = value | ((byte & 127UL) << (7 * i))
    if byte < 128UL {
      return value
    }
  }
  raise Malformed("unterminated varint")
}

///|
fn Decoder::take(self : Decoder, length : Int32) -> Bytes raise WireError {
  if length < 0 || length > self.remaining() {
    raise Truncated
  }
  let result = self.data[self.position:self.position + length].to_owned()
  self.position += length
  result
}

///|
pub fn Decoder::delimited(self : Decoder) -> Bytes raise WireError {
  let length = self.varint()
  if length > self.limits.max_field_bytes.to_uint64() {
    raise LimitExceeded("field length")
  }
  self.take(length.to_int())
}

///|
/// Reads one field. Unknown field numbers remain available for callers to skip.
/// Deprecated Protobuf groups are rejected rather than recursively allocated.
pub fn Decoder::next(self : Decoder) -> Field? raise WireError {
  if self.remaining() == 0 {
    return None
  }
  if self.fields >= self.limits.max_fields {
    raise LimitExceeded("field count")
  }
  let key = self.varint()
  let number = key >> 3
  if number == 0UL || number > 0x1fffffffUL {
    raise Malformed("invalid protobuf field number")
  }
  let value = match (key & 7UL).to_int() {
    0 => Varint(self.varint())
    1 => {
      let data = self.take(8)
      let mut value = 0UL
      for i in 0..<8 {
        value = value | (data[i].to_uint64() << (8 * i))
      }
      Fixed64(value)
    }
    2 => Blob(self.delimited())
    5 => {
      let data = self.take(4)
      let mut value = 0U
      for i in 0..<4 {
        value = value | (data[i].to_uint() << (8 * i))
      }
      Fixed32(value)
    }
    _ => raise Malformed("unsupported protobuf wire type")
  }
  self.fields += 1
  Some({ number: number.to_int(), value, })
}

///|
pub fn decode_fields(
  data : BytesView,
  limits~ : Limits = Limits::default(),
) -> Array[Field] raise WireError {
  let decoder = Decoder::new(data, limits~)
  let out = []
  while decoder.next() is Some(field) {
    out.push(field)
  }
  out
}
