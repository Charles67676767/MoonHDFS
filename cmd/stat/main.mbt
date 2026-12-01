///|
async fn main {
  stat_file() catch {
    @ipc.Remote(exception, message, fatal~) => {
      println("HDFS error: \{exception}: \{message} (fatal=\{fatal})")
      @env.exit(1)
    }
    error => {
      println("HDFS request failed: \{error}")
      @env.exit(1)
    }
  }
}

///|
async fn stat_file() -> Unit {
  let args = @env.args()
  if args.length() != 3 {
    println(
      "Usage: moon run cmd/stat --target native -- hdfs://HOST:PORT/PATH USER",
    )
    @env.exit(2)
  }
  let endpoint = @config.parse_uri(args[1])
  let client = @client.Client::connect(args[1], args[2])
  defer client.close()
  match client.stat(endpoint.path) {
    None => {
      println("not found")
      @env.exit(1)
    }
    Some(status) =>
      println(
        "length=\{status.length} permission=\{status.permission} owner=\{status.owner} group=\{status.group}",
      )
  }
}
