///|
#derive(Eq, @debug.Debug)
pub(all) enum FileType {
  Directory
  File
  Symlink
}

///|
#derive(Eq, @debug.Debug)
pub struct FileStatus {
  file_type : FileType
  name : Bytes
  length : UInt64
  permission : UInt32
  owner : String
  group : String
  modification_time : UInt64
  access_time : UInt64
  replication : UInt32
  block_size : UInt64
  file_id : UInt64
}

///|
pub fn FileStatus::name_string(
  self : FileStatus,
) -> String raise @wire.WireError {
  @utf8.decode(self.name) catch {
    _ => raise @wire.Malformed("file name is not UTF-8")
  }
}

///|
#derive(Eq, @debug.Debug)
pub struct ListingPage {
  entries : Array[FileStatus]
  remaining : UInt32
  next_start_after : Bytes?
}

///|
fn validate_path(path : String) -> Unit raise @wire.WireError {
  if !path.has_prefix("/") ||
    path.contains("\u0000") ||
    path.contains("\n") ||
    path.contains("\r") {
    raise @wire.Malformed(
      "expected an absolute HDFS path without control characters",
    )
  }
}

///|
pub fn file_info_request(path : String) -> Bytes raise @wire.WireError {
  validate_path(path)
  let out = @wire.Encoder::new()
  out.string(1, path)
  out.finish()
}

///|
pub fn listing_request(
  path : String,
  start_after~ : Bytes = b"",
) -> Bytes raise @wire.WireError {
  validate_path(path)
  let out = @wire.Encoder::new()
  out.string(1, path)
  out.bytes(2, start_after)
  out.boolean(3, false)
  out.finish()
}

///|
fn decode_permission(
  data : Bytes,
  limits : @wire.Limits,
) -> UInt32 raise @wire.WireError {
  let decoder = @wire.Decoder::new(data, limits~)
  let mut permission : UInt32? = None
  while decoder.next() is Some(field) {
    if field.number == 1 {
      permission = Some(field.uint32())
    }
  }
  guard permission is Some(value) else {
    raise @wire.Malformed("missing permission value")
  }
  if value > 0xffffU {
    raise @wire.Malformed("invalid permission bits")
  }
  value
}

///|
pub fn decode_file_status(
  data : BytesView,
  limits~ : @wire.Limits = @wire.Limits::default(),
) -> FileStatus raise @wire.WireError {
  let decoder = @wire.Decoder::new(data, limits~)
  let mut seen = 0
  let mut file_type = File
  let mut name = b""
  let mut length = 0UL
  let mut permission = 0U
  let mut owner = ""
  let mut group = ""
  let mut modification_time = 0UL
  let mut access_time = 0UL
  let mut replication = 0U
  let mut block_size = 0UL
  let mut file_id = 0UL
  while decoder.next() is Some(field) {
    match field.number {
      1 => {
        file_type = match field.uint() {
          1UL => Directory
          2UL => File
          3UL => Symlink
          _ => raise @wire.Malformed("unknown file type")
        }
        seen = seen | 1
      }
      2 => {
        name = field.bytes()
        seen = seen | 2
      }
      3 => {
        length = field.uint()
        seen = seen | 4
      }
      4 => {
        permission = decode_permission(field.bytes(), limits)
        seen = seen | 8
      }
      5 => {
        owner = field.string()
        seen = seen | 16
      }
      6 => {
        group = field.string()
        seen = seen | 32
      }
      7 => {
        modification_time = field.uint()
        seen = seen | 64
      }
      8 => {
        access_time = field.uint()
        seen = seen | 128
      }
      10 => replication = field.uint32()
      11 => block_size = field.uint()
      13 => file_id = field.uint()
      _ => ()
    }
  }
  if seen != 255 {
    raise @wire.Malformed("missing required file status fields")
  }
  {
    file_type,
    name,
    length,
    permission,
    owner,
    group,
    modification_time,
    access_time,
    replication,
    block_size,
    file_id,
  }
}

///|
pub fn decode_file_info(
  data : BytesView,
  limits~ : @wire.Limits = @wire.Limits::default(),
) -> FileStatus? raise @wire.WireError {
  let decoder = @wire.Decoder::new(data, limits~)
  let mut result = None
  while decoder.next() is Some(field) {
    if field.number == 1 {
      result = Some(decode_file_status(field.bytes(), limits~))
    }
  }
  result
}

///|
pub fn decode_listing(
  data : BytesView,
  limits~ : @wire.Limits = @wire.Limits::default(),
) -> ListingPage? raise @wire.WireError {
  let outer = @wire.Decoder::new(data, limits~)
  let mut result = None
  while outer.next() is Some(field) {
    if field.number != 1 {
      continue
    }
    let decoder = @wire.Decoder::new(field.bytes(), limits~)
    let entries = []
    let mut remaining : UInt32? = None
    while decoder.next() is Some(item) {
      match item.number {
        1 => entries.push(decode_file_status(item.bytes(), limits~))
        2 => remaining = Some(item.uint32())
        _ => ()
      }
    }
    guard remaining is Some(count) else {
      raise @wire.Malformed("missing listing continuation count")
    }
    if count > 0U && entries.is_empty() {
      raise @wire.Malformed("non-progressing directory listing")
    }
    let next_start_after = if count == 0U {
      None
    } else {
      Some(entries[entries.length() - 1].name)
    }
    result = Some({ entries, remaining: count, next_start_after, })
  }
  result
}
