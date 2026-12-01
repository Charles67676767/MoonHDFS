///|
pub async fn Client::block_locations(
  self : Client,
  path : String,
  offset : UInt64,
  length : UInt64,
) -> @namenode.LocatedBlocks? {
  let response = self.call(
    "getBlockLocations",
    @namenode.block_locations_request(path, offset, length),
  )
  @namenode.decode_block_locations(response, limits=self.limits)
}

///|
/// Streams verified packets to consume. Backpressure follows the async callback.
/// A missing/changed file or any transport/callback error aborts and closes this client.
pub async fn Client::read(
  self : Client,
  path : String,
  consume : async (Bytes) -> Unit,
  offset~ : UInt64 = 0UL,
  length~ : UInt64? = None,
) -> UInt64 {
  if self.closed {
    raise Closed
  }
  if self.reading || self.busy {
    raise ConcurrentCall
  }
  self.reading = true
  defer {
    self.reading = false
  }
  errdefer self.close()
  guard self.stat(path) is Some(status) else { raise NotFound(path) }
  if status.file_type != @namenode.File {
    raise NotFile(path)
  }
  if status.length > 0x7fffffffffffffffUL || offset > status.length {
    raise InvalidRange
  }
  let available = status.length - offset
  let length = match length {
    None => available
    Some(value) => {
      if value > 0xffffffffffffffffUL - offset {
        raise InvalidRange
      }
      if value < available {
        value
      } else {
        available
      }
    }
  }
  let end = offset + length
  if length == 0UL {
    // getFileInfo alone does not enforce file read permission, even for an empty file.
    guard self.block_locations(path, offset, 0UL) is Some(locations) else {
      raise NotFound(path)
    }
    if locations.file_length != status.length {
      raise FileChanged
    }
    if locations.under_construction {
      raise Unsupported("reading files under construction")
    }
    return 0UL
  }
  let mut position = offset
  while position < end {
    if self.closed {
      raise Closed
    }
    // Bound each NameNode metadata response independently of total file size.
    let remaining = end - position
    let window = if remaining < 64UL * 1024UL * 1024UL {
      remaining
    } else {
      64UL * 1024UL * 1024UL
    }
    guard self.block_locations(path, position, window) is Some(locations) else {
      raise NotFound(path)
    }
    if locations.under_construction || !locations.last_block_complete {
      raise Unsupported("reading files under construction")
    }
    if locations.file_length != status.length {
      raise FileChanged
    }
    let before = position
    for block in locations.blocks {
      let block_end = block.offset + block.block.num_bytes
      if block_end <= position {
        continue
      }
      if block.offset > position {
        raise @wire.Malformed("gap in block locations")
      }
      let length = if block_end < end {
        block_end - position
      } else {
        end - position
      }
      if length == 0UL {
        break
      }
      self.read_block(block, position - block.offset, length, consume)
      position += length
      if position == end {
        break
      }
    }
    if position == before {
      raise @wire.Malformed("block locations made no progress")
    }
  }
  length
}

///|
async fn read_delimited(peer : @socket.Tcp, limits : @wire.Limits) -> Bytes {
  let prefix = []
  for _ in 0..<10 {
    let byte = peer.read_exactly(1)[0]
    prefix.push(byte)
    if byte < b'\x80' {
      let size = @wire.Decoder::new(Bytes::from_array(prefix)).varint()
      if size > limits.max_field_bytes.to_uint64() {
        raise @wire.LimitExceeded("DataNode response length")
      }
      return peer.read_exactly(size.to_int())
    }
  }
  raise @wire.Malformed("invalid DataNode response length")
}

///|
async fn read_packet(
  peer : @socket.Tcp,
  info : @datanode.ReadInfo,
  limits : @wire.Limits,
) -> @datanode.ReadPacket {
  let prefix = peer.read_exactly(6)
  let payload_size = @wire.frame_length(prefix[:4], limits~)
  let header_size = prefix[4].to_int() * 256 + prefix[5].to_int()
  if payload_size < 4 || header_size == 0 {
    raise @wire.Malformed("invalid DataNode packet lengths")
  }
  let total = payload_size.to_uint64() + header_size.to_uint64() + 2UL
  if total > limits.max_message_bytes.to_uint64() {
    raise @wire.LimitExceeded("DataNode packet length")
  }
  let rest = peer.read_exactly(total.to_int() - 6)
  @datanode.decode_read_packet(
    prefix + rest,
    info.bytes_per_checksum,
    info.kind,
    limits~,
  )
}

///|
async fn Client::read_block(
  self : Client,
  located : @namenode.LocatedBlock,
  offset : UInt64,
  length : UInt64,
  consume : async (Bytes) -> Unit,
) -> Unit {
  if located.corrupt || located.replicas.is_empty() {
    raise BlockUnavailable(located.block.block_id)
  }
  let replica = located.replicas[0]
  let peer = @async.with_timeout(self.timeout_ms, () => {
    @socket.Tcp::connect_to_host(replica.ip_addr, port=replica.port)
  })
  self.data_connection = Some(peer)
  defer {
    peer.close()
    self.data_connection = None
  }
  let info = @async.with_timeout(self.timeout_ms, () => {
    peer.write(
      @datanode.read_block_request(
        located.block,
        located.token,
        "MoonHDFS",
        offset,
        length,
      ),
    )
    @datanode.decode_read_response(
      read_delimited(peer, self.limits),
      offset,
      limits=self.limits,
    )
  })
  let chunk_size = info.bytes_per_checksum.to_uint64()
  let requested_end = offset + length
  let padding = (chunk_size - requested_end % chunk_size) % chunk_size
  let padded_end = if padding < located.block.num_bytes - requested_end {
    requested_end + padding
  } else {
    located.block.num_bytes
  }
  let mut next_offset = info.chunk_offset
  let mut sequence = 0UL
  while true {
    if self.closed {
      raise Closed
    }
    let packet = @async.with_timeout(self.timeout_ms, () => {
      read_packet(peer, info, self.limits)
    })
    if packet.header.sequence != sequence || packet.header.offset != next_offset {
      raise @wire.Malformed("DataNode packet sequence or offset mismatch")
    }
    if packet.header.last {
      if next_offset != padded_end {
        raise @wire.Malformed("premature end of block read")
      }
      @async.with_timeout(self.timeout_ms, () => {
        peer.write(@datanode.read_status())
      })
      break
    }
    if packet.data.is_empty() ||
      packet.data.length().to_uint64() > padded_end - next_offset {
      raise @wire.Malformed("DataNode packet exceeds requested chunk range")
    }
    let packet_end = next_offset + packet.data.length().to_uint64()
    if packet_end < padded_end && packet_end % chunk_size != 0UL {
      raise @wire.Malformed("packet does not end on a checksum boundary")
    }
    let start = if offset > next_offset {
      (offset - next_offset).to_int()
    } else {
      0
    }
    let stop = if requested_end < packet_end {
      (requested_end - next_offset).to_int()
    } else {
      packet.data.length()
    }
    if stop > start {
      consume(packet.data[start:stop].to_owned())
    }
    next_offset = packet_end
    sequence += 1UL
  }
}
