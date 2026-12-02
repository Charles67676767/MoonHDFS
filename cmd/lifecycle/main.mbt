///|
async fn main {
  let args = @env.args()
  if args.length() != 3 {
    println("Usage: lifecycle URI USER")
    @env.exit(2)
  }
  let endpoint = @config.parse_uri(args[1])
  for _ in 0..<5 {
    let client = @client.Client::connect(args[1], args[2])
    client.stat(endpoint.path) |> ignore
    client.close()
  }
  let before = @fs.readdir("/proc/self/fd").length()
  for i in 0..<100 {
    let client = @client.Client::connect(args[1], args[2])
    defer client.close()
    client.write(endpoint.path + ".cycle-\{i}", () => None) |> ignore
    client.stat(endpoint.path) |> ignore
    client.close()
    client.close()
  }
  let after = @fs.readdir("/proc/self/fd").length()
  if after > before + 5 {
    raise @client.Unsupported("file descriptor leak")
  }
  let client = @client.Client::connect(args[1], args[2])
  defer client.close()
  let cancelled = try {
    client.read(endpoint.path, _ => client.close()) |> ignore
    false
  } catch {
    @client.Closed => true
    _ => false
  }
  if !cancelled {
    raise @client.Unsupported("read cancellation failed")
  }
  let writer = @client.Client::connect(args[1], args[2])
  defer writer.close()
  let mut sent = false
  writer.write(endpoint.path + ".renewed", () => {
    if !sent {
      sent = true
      Some(b"renewal")
    } else {
      @async.sleep(11000)
      None
    }
  })
  |> ignore
  println(
    "lifecycle passed: descriptors before=\{before} after=\{after}; 100 writes; cancellation; renewal",
  )
}
