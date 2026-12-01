///|
#derive(Eq, @debug.Debug)
pub(all) enum Kind {
  Ieee
  Castagnoli
}

///|
#derive(Eq, @debug.Debug)
pub(all) suberror ChecksumError {
  Mismatch(chunk~ : Int32, expected~ : UInt32, actual~ : UInt32)
}

///|
pub struct Crc32 {
  polynomial : UInt32
  mut state : UInt32
}

///|
pub fn Crc32::new(kind : Kind) -> Crc32 {
  {
    polynomial: match kind {
      Ieee => 0xedb88320U
      Castagnoli => 0x82f63b78U
    },
    state: 0xffffffffU,
  }
}

///|
pub fn Crc32::update(self : Crc32, bytes : BytesView) -> Unit {
  for byte in bytes {
    self.state = self.state ^ byte.to_uint()
    for _ in 0..<8 {
      self.state = if (self.state & 1U) == 1U {
        (self.state >> 1) ^ self.polynomial
      } else {
        self.state >> 1
      }
    }
  }
}

///|
pub fn Crc32::finish(self : Crc32) -> UInt32 {
  self.state ^ 0xffffffffU
}

///|
pub fn crc32(data : BytesView, kind : Kind) -> UInt32 {
  let crc = Crc32::new(kind)
  crc.update(data)
  crc.finish()
}

///|
/// Verifies Hadoop's big-endian per-chunk CRC words, including a short final chunk.
pub fn verify_chunks(
  data : BytesView,
  checksums : BytesView,
  bytes_per_checksum : Int32,
  kind : Kind,
) -> Unit raise {
  if bytes_per_checksum <= 0 {
    raise @wire.Malformed("bytes per checksum must be positive")
  }
  let chunks = if data.is_empty() {
    0
  } else {
    (data.length() - 1) / bytes_per_checksum + 1
  }
  if chunks > 0x1fffffff {
    raise @wire.LimitExceeded("checksum count")
  }
  if checksums.length() != chunks * 4 {
    raise @wire.Malformed("checksum byte count does not match data")
  }
  let mut position = 0
  for chunk in 0..<chunks {
    let remaining = data.length() - position
    let length = if bytes_per_checksum < remaining {
      bytes_per_checksum
    } else {
      remaining
    }
    let actual = crc32(data[position:position + length], kind)
    let mut expected = 0U
    for i in 0..<4 {
      expected = (expected << 8) | checksums[chunk * 4 + i].to_uint()
    }
    if actual != expected {
      raise Mismatch(chunk~, expected~, actual~)
    }
    position += length
  }
}
