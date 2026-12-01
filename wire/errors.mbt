///|
#derive(Eq, @debug.Debug)
pub(all) suberror WireError {
  Truncated
  Malformed(String)
  LimitExceeded(String)
}

///|
/// Resource budgets applied before allocation and while parsing a message.
#derive(Eq, @debug.Debug)
pub struct Limits {
  max_message_bytes : Int32
  max_field_bytes : Int32
  max_fields : Int32
}

///|
pub fn Limits::new(
  max_message_bytes~ : Int32 = 8 * 1024 * 1024,
  max_field_bytes~ : Int32 = 4 * 1024 * 1024,
  max_fields~ : Int32 = 65536,
) -> Limits raise WireError {
  if max_message_bytes <= 0 || max_field_bytes <= 0 || max_fields <= 0 {
    raise Malformed("resource limits must be positive")
  }
  if max_field_bytes > max_message_bytes {
    raise Malformed("field limit exceeds message limit")
  }
  { max_message_bytes, max_field_bytes, max_fields, }
}

///|
pub fn Limits::default() -> Limits {
  {
    max_message_bytes: 8 * 1024 * 1024,
    max_field_bytes: 4 * 1024 * 1024,
    max_fields: 65536,
  }
}

///|
pub fn Limits::check_message(
  self : Limits,
  length : Int32,
) -> Unit raise WireError {
  if length < 0 {
    raise Malformed("negative message length")
  }
  if length > self.max_message_bytes {
    raise LimitExceeded("message length")
  }
}
