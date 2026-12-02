///|
#derive(Eq, @debug.Debug)
pub(all) suberror ClientError {
  Closed
  ConcurrentCall
  CallIdExhausted
  InvalidTimeout
  RandomUnavailable
  NotFound(String)
  NotFile(String)
  InvalidRange
  Unsupported(String)
  BlockUnavailable(UInt64)
  FileChanged
}

///|
/// A sequential Hadoop IPC connection. Overlapping calls are rejected explicitly.
pub struct Client {
  connection : @socket.Tcp
  client_id : Bytes
  limits : @wire.Limits
  timeout_ms : Int32
  mut next_call_id : Int32
  mut busy : Bool
  mut closed : Bool
  mut reading : Bool
  mut data_connection : @socket.Tcp?
  mut lease_connection : Client?
  uri : String
  user : String
}

///|
/// Connects with SIMPLE authentication. Kerberos and HA negotiation are not enabled.
pub async fn Client::connect(
  uri : String,
  user : String,
  timeout_ms~ : Int32 = 10000,
  client_id~ : Bytes? = None,
  limits~ : @wire.Limits = @wire.Limits::default(),
) -> Client {
  if timeout_ms <= 0 {
    raise InvalidTimeout
  }
  let endpoint = @config.parse_uri(uri)
  let client_id = match client_id {
    Some(id) => id
    None =>
      match @env.rand(16) {
        Some(id) => id
        None => raise RandomUnavailable
      }
  }
  let context = @ipc.connection_context(user, client_id, limits~)
  @async.with_timeout(timeout_ms, () => {
    let connection = @socket.Tcp::connect_to_host(
      endpoint.host,
      port=endpoint.port,
    )
    errdefer connection.close()
    connection.write(context)
    {
      connection,
      client_id,
      limits,
      timeout_ms,
      next_call_id: 0,
      busy: false,
      closed: false,
      reading: false,
      data_connection: None,
      lease_connection: None,
      uri,
      user,
    }
  })
}

///|
pub fn Client::close(self : Client) -> Unit {
  if !self.closed {
    self.closed = true
    self.connection.close()
    if self.lease_connection is Some(lease) {
      self.lease_connection = None
      lease.close()
    }
    if self.data_connection is Some(connection) {
      connection.close()
      self.data_connection = None
    }
  }
}

///|
pub async fn Client::call(
  self : Client,
  rpc_method : String,
  request : BytesView,
) -> Bytes {
  if self.closed {
    raise Closed
  }
  if self.busy {
    raise ConcurrentCall
  }
  if self.next_call_id == 2147483647 {
    raise CallIdExhausted
  }
  let call_id = self.next_call_id
  let frame = @ipc.encode_request(
    call_id,
    self.client_id,
    rpc_method,
    request,
    limits=self.limits,
  )
  self.next_call_id += 1
  self.busy = true
  defer {
    self.busy = false
  }
  errdefer self.close()
  @async.with_timeout(self.timeout_ms, () => {
    self.connection.write(frame)
    let header = self.connection.read_exactly(4)
    let length = @wire.frame_length(header, limits=self.limits)
    let response = self.connection.read_exactly(length)
    @ipc.decode_response(response, call_id, limits=self.limits)
  })
}

///|
pub async fn Client::stat(
  self : Client,
  path : String,
) -> @namenode.FileStatus? {
  let response = self.call("getFileInfo", @namenode.file_info_request(path))
  @namenode.decode_file_info(response, limits=self.limits)
}

///|
/// Returns one server page. Continue with next_start_after until remaining is zero.
pub async fn Client::list_page(
  self : Client,
  path : String,
  start_after~ : Bytes = b"",
) -> @namenode.ListingPage? {
  let response = self.call(
    "getListing",
    @namenode.listing_request(path, start_after~),
  )
  @namenode.decode_listing(response, limits=self.limits)
}
