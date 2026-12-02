///|
/// Creates and streams a file. Success requires packet acknowledgements and complete.
/// Source chunks are bounded to 8 MiB; empty chunks are rejected to ensure progress.
pub async fn Client::write(
  self : Client,
  path : String,
  source : async () -> Bytes?,
  overwrite~ : Bool = false,
  replication~ : UInt32 = 3U,
  block_size~ : UInt64 = 8UL * 1024UL * 1024UL,
  permission~ : UInt32 = 420U,
  checksum~ : @checksum.Kind = @checksum.Castagnoli,
) -> UInt64 {
  if self.closed {
    raise Closed
  }
  if self.reading || self.busy {
    raise ConcurrentCall
  }
  let identity = []
  for byte in self.client_id {
    identity.push(byte.to_int().to_string())
  }
  let name = "MoonHDFS-\{@env.now()}-\{identity.join("-")}"
  let request = @namenode.create_request(
    path, name, overwrite, replication, block_size, permission,
  )
  self.reading = true
  defer {
    self.reading = false
  }
  errdefer self.close()
  let response = self.call("create", request)
  guard @namenode.decode_file_info(response) is Some(status) else {
    raise @wire.Malformed("missing created file status")
  }
  let lease = Client::connect(self.uri, self.user, timeout_ms=self.timeout_ms)
  self.lease_connection = Some(lease)
  defer {
    self.lease_connection = None
    lease.close()
  }
  let mut total = 0UL
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      while true {
        for _ in 0..<100 {
          @async.sleep(100)
          if self.closed {
            raise Closed
          }
        }
        let request = @wire.Encoder::new()
        request.string(1, name)
        lease.call("renewLease", request.finish()) |> ignore
      }
    })
    let mut previous = None
    let mut pending = b""
    let mut consumed = 0
    let mut eof = false
    while !eof {
      if consumed == pending.length() {
        match source() {
          None => {
            eof = true
            continue
          }
          Some(bytes) => {
            if bytes.is_empty() || bytes.length() > 8 * 1024 * 1024 {
              raise @wire.LimitExceeded(
                "source chunk must contain 1..8 MiB bytes",
              )
            }
            pending = bytes
            consumed = 0
          }
        }
      }
      let allocated = @namenode.allocated_block(
        self.call(
          "addBlock",
          @namenode.allocation_request(path, name, previous, status.file_id),
        ),
      )
      if allocated.replicas.length().reinterpret_as_uint() != replication {
        raise BlockUnavailable(allocated.block.block_id)
      }
      let replica = allocated.replicas[0]
      let peer = @async.with_timeout(self.timeout_ms, () => {
        @socket.Tcp::connect_to_host(replica.ip_addr, port=replica.port)
      })
      self.data_connection = Some(peer)
      let mut offset = 0UL
      {
        defer {
          peer.close()
          self.data_connection = None
        }
        let targets = []
        for i in 1..<allocated.replicas.length() {
          targets.push(allocated.replicas[i].encoded)
        }
        @async.with_timeout(self.timeout_ms, () => {
          peer.write(
            @datanode.write_block_request(
              allocated.block,
              allocated.token,
              name,
              targets,
              checksum,
            ),
          )
          @datanode.check_write_response(read_delimited(peer, self.limits))
        })
        let mut sequence = 0UL
        while offset < block_size && !eof {
          let packet : Array[Byte] = []
          let capacity = if block_size - offset < 32768UL {
            (block_size - offset).to_int()
          } else {
            32768
          }
          while packet.length() < capacity && !eof {
            if consumed == pending.length() {
              match source() {
                None => {
                  eof = true
                  continue
                }
                Some(bytes) => {
                  if bytes.is_empty() || bytes.length() > 8 * 1024 * 1024 {
                    raise @wire.LimitExceeded(
                      "source chunk must contain 1..8 MiB bytes",
                    )
                  }
                  pending = bytes
                  consumed = 0
                }
              }
            }
            let amount = if pending.length() - consumed <
              capacity - packet.length() {
              pending.length() - consumed
            } else {
              capacity - packet.length()
            }
            for byte in pending[consumed:consumed + amount] {
              packet.push(byte)
            }
            consumed += amount
          }
          if !packet.is_empty() {
            let data = Bytes::from_array(packet)
            if total > 0x7fffffffffffffffUL - data.length().to_uint64() {
              raise InvalidRange
            }
            @async.with_timeout(self.timeout_ms, () => {
              peer.write(
                @datanode.write_packet(data, offset, sequence, false, checksum),
              )
              @datanode.check_pipeline_ack(
                read_delimited(peer, self.limits),
                sequence,
                allocated.replicas.length(),
              )
            })
            offset += data.length().to_uint64()
            total += data.length().to_uint64()
            sequence += 1UL
          }
        }
        @async.with_timeout(self.timeout_ms, () => {
          peer.write(
            @datanode.write_packet(b"", offset, sequence, true, checksum),
          )
          @datanode.check_pipeline_ack(
            read_delimited(peer, self.limits),
            sequence,
            allocated.replicas.length(),
          )
        })
      }
      previous = Some(
        @datanode.Block::new(
          allocated.block.pool_id,
          allocated.block.block_id,
          allocated.block.generation_stamp,
          offset,
        ),
      )
    }
    @async.with_timeout(self.timeout_ms, () => {
      while !@namenode.boolean_result(
              self.call(
                "complete",
                @namenode.completion_request(
                  path,
                  name,
                  previous,
                  status.file_id,
                ),
              ),
            ) {
        @async.sleep(100)
      }
    })
    group.return_immediately()
  })
  total
}
