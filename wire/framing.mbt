///|
/// Hadoop RPC uses a four-byte unsigned network-order length prefix.
pub fn frame(
  payload : BytesView,
  limits~ : Limits = Limits::default(),
) -> Bytes raise WireError {
  limits.check_message(payload.length())
  let length = payload.length().reinterpret_as_uint()
  let out : Array[Byte] = []
  for shift in [24, 16, 8, 0] {
    out.push((length >> shift).to_byte())
  }
  for byte in payload {
    out.push(byte)
  }
  Bytes::from_array(out)
}

///|
pub fn frame_length(
  header : BytesView,
  limits~ : Limits = Limits::default(),
) -> Int32 raise WireError {
  if header.length() != 4 {
    raise Truncated
  }
  let mut value = 0UL
  for byte in header {
    value = (value << 8) | byte.to_uint64()
  }
  if value > limits.max_message_bytes.to_uint64() {
    raise LimitExceeded("RPC frame length")
  }
  value.to_int()
}

///|
/// Incremental parser: at most one bounded pending payload is retained.
pub struct FrameDecoder {
  limits : Limits
  header : Array[Byte]
  payload : Array[Byte]
  mut expected : Int32?
  mut failed : Bool
}

///|
pub fn FrameDecoder::new(limits~ : Limits = Limits::default()) -> FrameDecoder {
  { limits, header: [], payload: [], expected: None, failed: false, }
}

///|
pub fn FrameDecoder::feed(
  self : FrameDecoder,
  chunk : BytesView,
) -> Array[Bytes] raise WireError {
  if self.failed {
    raise Malformed("frame decoder is unusable after an error")
  }
  let frames = []
  for byte in chunk {
    match self.expected {
      None => {
        self.header.push(byte)
        if self.header.length() == 4 {
          let length = {
            errdefer {
              self.failed = true
            }
            frame_length(Bytes::from_array(self.header), limits=self.limits)
          }
          self.header.clear()
          if length == 0 {
            frames.push(b"")
          } else {
            self.expected = Some(length)
          }
        }
      }
      Some(length) => {
        self.payload.push(byte)
        if self.payload.length() == length {
          frames.push(Bytes::from_array(self.payload))
          self.payload.clear()
          self.expected = None
        }
      }
    }
  }
  frames
}

///|
pub fn FrameDecoder::finish(self : FrameDecoder) -> Unit raise WireError {
  if self.failed {
    raise Malformed("frame decoder is unusable after an error")
  }
  if !self.header.is_empty() || self.expected is Some(_) {
    raise Truncated
  }
}
