///|
suberror CliError {
  Usage
  DestinationExists(String)
}

///|
fn help() -> Unit {
  println("MoonHDFS \{@hdfs.version}")
  println("Usage: moonhdfs stat|ls URI USER")
  println("       moonhdfs get URI USER DEST [OFFSET LENGTH]")
  println("       moonhdfs put URI USER SOURCE [--overwrite]")
  println("       moonhdfs mkdir URI USER [--parents]")
  println("       moonhdfs mv URI USER ABSOLUTE_DESTINATION")
  println("       moonhdfs rm URI USER [--recursive]")
  println("       moonhdfs --version | --help")
  println(
    "SIMPLE authentication; get refuses to overwrite existing local files.",
  )
}

///|
async fn main {
  run() catch {
    error => {
      let message = match error {
        Usage => "invalid arguments; use --help"
        DestinationExists(path) => "local destination already exists: \{path}"
        @client.NotFound(path) => "HDFS path not found: \{path}"
        @client.NotFile(path) => "HDFS path is not a regular file: \{path}"
        @client.InvalidRange => "invalid file range"
        @client.Unsupported(message) | @namenode.Unsupported(message) => message
        @client.FileChanged => "file changed during the read"
        @client.BlockUnavailable(id) => "no usable replica for block \{id}"
        @wire.Malformed(message) | @wire.LimitExceeded(message) => message
        @wire.Truncated => "truncated protocol response"
        @ipc.Remote(exception, message, fatal~) =>
          "\{exception}: \{message} (fatal=\{fatal})"
        @datanode.Remote(status, message) =>
          "DataNode status \{status}: \{message}"
        @datanode.UnsupportedChecksum(kind) =>
          "unsupported checksum type \{kind}"
        @checksum.Mismatch(chunk~, expected~, actual~) =>
          "checksum mismatch in chunk \{chunk}: expected \{expected}, got \{actual}"
        other => "\{other}"
      }
      @stdio.stderr.write(@utf8.encode("MoonHDFS: \{message}\n"))
      @env.exit(1)
    }
  }
}

///|
async fn run() -> Unit {
  let args = @env.args()
  if args.length() == 2 && args[1] == "--version" {
    println(@hdfs.version)
    return
  }
  if args.length() == 1 || (args.length() == 2 && args[1] == "--help") {
    help()
    return
  }
  if args.length() < 4 {
    raise Usage
  }
  let command = args[1]
  if !["stat", "ls", "get", "put", "mkdir", "mv", "rm"].contains(command) {
    raise Usage
  }
  if command == "get" {
    if args.length() != 5 && args.length() != 7 {
      raise Usage
    }
  } else if command == "put" {
    if args.length() != 5 && !(args.length() == 6 && args[5] == "--overwrite") {
      raise Usage
    }
  } else if command == "mv" {
    if args.length() != 5 {
      raise Usage
    }
  } else if command == "mkdir" || command == "rm" {
    let flag = if command == "mkdir" { "--parents" } else { "--recursive" }
    if args.length() != 4 && !(args.length() == 5 && args[4] == flag) {
      raise Usage
    }
  } else if args.length() != 4 {
    raise Usage
  }
  let endpoint = @config.parse_uri(args[2])
  let offset = if args.length() == 7 {
    @string.parse_uint64(args[5])
  } else {
    0UL
  }
  let length = if args.length() == 7 {
    Some(@string.parse_uint64(args[6]))
  } else {
    None
  }
  let client = @client.Client::connect(args[2], args[3])
  defer client.close()
  match command {
    "stat" => {
      guard client.stat(endpoint.path) is Some(status) else {
        raise @client.NotFound(endpoint.path)
      }
      println(
        "length=\{status.length} permission=\{status.permission} owner=\{status.owner} group=\{status.group}",
      )
    }
    "ls" => {
      let mut start_after = b""
      while true {
        guard client.list_page(endpoint.path, start_after~) is Some(page) else {
          raise @client.NotFound(endpoint.path)
        }
        for entry in page.entries {
          println(entry.name_string())
        }
        guard page.next_start_after is Some(next) else { break }
        if next == start_after {
          raise @wire.Malformed("directory pagination made no progress")
        }
        start_after = next
      }
    }
    "get" => download(client, endpoint.path, args[4], offset, length)
    "mkdir" => client.mkdir(endpoint.path, recursive=args.length() == 5)
    "mv" => client.rename(endpoint.path, args[4])
    "rm" =>
      if !client.delete(endpoint.path, recursive=args.length() == 5) {
        raise @client.NotFound(endpoint.path)
      }
    "put" => {
      let input = @fs.open(args[4], mode=@fs.ReadOnly)
      defer input.close()
      let count = client.write(
        endpoint.path,
        () => input.read(),
        overwrite=args.length() == 6,
      )
      println("Uploaded \{count} bytes")
    }
    _ => raise Usage
  }
}

///|
async fn download(
  client : @client.Client,
  path : String,
  destination : String,
  offset : UInt64,
  length : UInt64?,
) -> Unit {
  if @fs.exists(destination) {
    raise DestinationExists(destination)
  }
  let temporary = "\{destination}.moonhdfs-\{@env.now()}.part"
  let output = @fs.create(temporary)
  errdefer (@fs.remove(temporary, allow_missing=true) catch { _ => () })
  defer output.close()
  let count = client.read(path, bytes => output.write(bytes), offset~, length~)
  output.close()
  @fs.rename(temporary, destination, replace=false)
  println("Downloaded \{count} bytes")
}
