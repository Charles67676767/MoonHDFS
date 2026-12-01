///|
#derive(Eq, @debug.Debug)
pub(all) suberror ConfigError {
  InvalidUri(String)
}

///|
#derive(Eq, @debug.Debug)
pub struct Endpoint {
  host : String
  port : UInt16
  path : String
}

///|
fn hex_digit(byte : Byte) -> Int32? {
  let n = byte.to_int()
  if n >= 48 && n <= 57 {
    Some(n - 48)
  } else if n >= 65 && n <= 70 {
    Some(n - 55)
  } else if n >= 97 && n <= 102 {
    Some(n - 87)
  } else {
    None
  }
}

///|
fn decode_path(path : String) -> String raise ConfigError {
  let input = @utf8.encode(path)
  let out = []
  let mut i = 0
  while i < input.length() {
    let byte = input[i]
    if byte == b'%' {
      if input.length() - i < 3 {
        raise InvalidUri("incomplete percent escape")
      }
      match (hex_digit(input[i + 1]), hex_digit(input[i + 2])) {
        (Some(a), Some(b)) => out.push((a * 16 + b).to_byte())
        _ => raise InvalidUri("invalid percent escape")
      }
      i += 3
    } else {
      out.push(byte)
      i += 1
    }
  }
  for byte in out {
    if byte.to_int() < 32 || byte == b'\x7f' {
      raise InvalidUri("control character in path")
    }
  }
  @utf8.decode(Bytes::from_array(out)) catch {
    _ => raise InvalidUri("path is not UTF-8")
  }
}

///|
fn parse_port(text : String) -> UInt16 raise ConfigError {
  if text.is_empty() {
    raise InvalidUri("empty port")
  }
  let mut port = 0
  for byte in @utf8.encode(text) {
    if byte < b'0' || byte > b'9' {
      raise InvalidUri("non-decimal port")
    }
    port = port * 10 + byte.to_int() - 48
    if port > 65535 {
      raise InvalidUri("port is out of range")
    }
  }
  if port == 0 {
    raise InvalidUri("port must be nonzero")
  }
  port.to_uint16()
}

///|
/// Parses explicit NameNode endpoints. Logical HA nameservices are future work.
/// Credentials, query parameters and fragments are deliberately not URI inputs.
pub fn parse_uri(uri : String) -> Endpoint raise ConfigError {
  guard uri.strip_prefix("hdfs://") is Some(rest) else {
    raise InvalidUri("expected hdfs:// scheme")
  }
  if uri.contains("?") || uri.contains("#") {
    raise InvalidUri("query and fragment are unsupported")
  }
  let rest = rest.to_owned()
  let slash = rest.find("/").unwrap_or(rest.length())
  let authority = rest[:slash].to_owned()
  let path = if slash == rest.length() { "/" } else { rest[slash:].to_owned() }
  if authority.is_empty() || authority.contains("@") {
    raise InvalidUri("empty authority or embedded credentials")
  }
  let (host, port) : (String, UInt16) = if authority.has_prefix("[") {
    guard authority.find("]") is Some(end) else {
      raise InvalidUri("unterminated IPv6 address")
    }
    let host = authority[1:end].to_owned()
    if !host.contains(":") {
      raise InvalidUri("brackets require an IPv6 literal")
    }
    let suffix = authority[end + 1:].to_owned()
    let port : UInt16 = if suffix.is_empty() {
      8020
    } else {
      guard suffix.strip_prefix(":") is Some(value) else {
        raise InvalidUri("invalid IPv6 authority suffix")
      }
      parse_port(value.to_owned())
    }
    for byte in @utf8.encode(host) {
      if byte != b':' && byte != b'.' && hex_digit(byte) is None {
        raise InvalidUri("invalid IPv6 address character")
      }
    }
    (host, port)
  } else {
    let parts = authority.split(":").map(s => s.to_owned()).to_array()
    if parts.length() > 2 {
      raise InvalidUri("IPv6 literals must use brackets")
    }
    let host = parts[0]
    let port : UInt16 = if parts.length() == 2 {
      parse_port(parts[1])
    } else {
      8020
    }
    if host.is_empty() {
      raise InvalidUri("empty host")
    }
    for byte in @utf8.encode(host) {
      let n = byte.to_int()
      if !((n >= 48 && n <= 57) ||
        (n >= 65 && n <= 90) ||
        (n >= 97 && n <= 122) ||
        byte == b'.' ||
        byte == b'-') {
        raise InvalidUri("invalid host character")
      }
    }
    (host, port)
  }
  { host, port, path: decode_path(path), }
}
