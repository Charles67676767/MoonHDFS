///|
#derive(Eq, @debug.Debug)
pub(all) suberror RpcError {
  Remote(String, String, fatal~ : Bool)
}

///|
fn request_header(
  call_id : Int32,
  client_id : BytesView,
  limits : @wire.Limits,
) -> Bytes raise @wire.WireError {
  if client_id.length() != 16 {
    raise @wire.Malformed("client ID must contain 16 bytes")
  }
  let header = @wire.Encoder::with_limits(limits)
  header.uint(1, 2UL)
  header.uint(2, 0UL)
  header.sint32(3, call_id)
  header.bytes(4, client_id)
  header.sint32(5, -1)
  header.finish()
}

///|
/// SIMPLE authentication connection setup; does not authenticate a Kerberos user.
pub fn connection_context(
  user : String,
  client_id : BytesView,
  limits~ : @wire.Limits = @wire.Limits::default(),
) -> Bytes raise @wire.WireError {
  if user.is_empty() ||
    user.contains("\u0000") ||
    user.contains("\n") ||
    user.contains("\r") {
    raise @wire.Malformed("invalid effective user")
  }
  let info = @wire.Encoder::with_limits(limits)
  info.string(1, user)
  let context = @wire.Encoder::with_limits(limits)
  context.bytes(2, info.finish())
  context.string(3, @hdfs.namenode_protocol)
  let header = request_header(-3, client_id, limits)
  let body = @wire.delimit(header, limits~) +
    @wire.delimit(context.finish(), limits~)
  b"hrpc\x09\x00\x00" + @wire.frame(body, limits~)
}

///|
pub fn encode_request(
  call_id : Int32,
  client_id : BytesView,
  rpc_method : String,
  body : BytesView,
  limits~ : @wire.Limits = @wire.Limits::default(),
) -> Bytes raise @wire.WireError {
  if call_id < 0 {
    raise @wire.Malformed("application call IDs must be nonnegative")
  }
  if rpc_method.is_empty() {
    raise @wire.Malformed("empty RPC method")
  }
  let method_header = @wire.Encoder::with_limits(limits)
  method_header.string(1, rpc_method)
  method_header.string(2, @hdfs.namenode_protocol)
  method_header.uint(3, 1UL)
  let payload = @wire.delimit(
      request_header(call_id, client_id, limits),
      limits~,
    ) +
    @wire.delimit(method_header.finish(), limits~) +
    @wire.delimit(body, limits~)
  @wire.frame(payload, limits~)
}

///|
/// Decodes a response payload after its four-byte transport length is removed.
/// Rejects mismatched call IDs, unknown statuses and trailing bytes.
pub fn decode_response(
  payload : BytesView,
  expected_call_id : Int32,
  limits~ : @wire.Limits = @wire.Limits::default(),
) -> Bytes raise {
  if expected_call_id < 0 {
    raise @wire.Malformed("invalid expected call ID")
  }
  let cursor = @wire.Decoder::new(payload, limits~)
  let header = @wire.Decoder::new(cursor.delimited(), limits~)
  let mut call_id : UInt32? = None
  let mut status : UInt64? = None
  let mut exception = ""
  let mut message = ""
  while header.next() is Some(field) {
    match field.number {
      1 => call_id = Some(field.uint32())
      2 => status = Some(field.uint())
      4 => exception = field.string()
      5 => message = field.string()
      _ => ()
    }
  }
  guard call_id is Some(id) else {
    raise @wire.Malformed("missing response call ID")
  }
  guard status is Some(status) else {
    raise @wire.Malformed("missing response status")
  }
  if id.to_uint64() != expected_call_id.to_uint64() {
    raise @wire.Malformed("response call ID mismatch")
  }
  match status {
    0UL => {
      let body = cursor.delimited()
      if cursor.remaining() != 0 {
        raise @wire.Malformed("trailing response bytes")
      }
      body
    }
    1UL | 2UL => {
      if cursor.remaining() != 0 {
        raise @wire.Malformed("trailing error response bytes")
      }
      raise Remote(exception, message, fatal=status == 2UL)
    }
    _ => raise @wire.Malformed("unknown RPC response status")
  }
}
