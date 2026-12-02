///|
async fn main {
  let args = @env.args()
  if args.length() != 5 {
    println("Usage: aggregate URI USER INPUT_DIRECTORY OUTPUT_FILE")
    @env.exit(2)
  }
  let client = @client.Client::connect(args[1], args[2])
  defer client.close()
  let mut cursor = b""
  let mut lines = 0UL
  let mut bytes = 0UL
  let mut files = 0UL
  while true {
    guard client.list_page(args[3], start_after=cursor) is Some(page) else {
      raise @client.NotFound(args[3])
    }
    for entry in page.entries {
      if entry.file_type != @namenode.File {
        continue
      }
      files += 1UL
      client.read(args[3] + "/" + entry.name_string(), chunk => {
        bytes += chunk.length().to_uint64()
        for byte in chunk {
          if byte == b'\x0a' {
            lines += 1UL
          }
        }
      })
      |> ignore
    }
    guard page.next_start_after is Some(next) else { break }
    if next == cursor {
      raise @client.Unsupported("non-progressing listing")
    }
    cursor = next
  }
  let result = @utf8.encode("files=\{files} lines=\{lines} bytes=\{bytes}\n")
  let mut sent = false
  client.write(args[4], () => {
    if sent {
      None
    } else {
      sent = true
      Some(result)
    }
  })
  |> ignore
  println("Wrote aggregation result to \{args[4]}")
}
