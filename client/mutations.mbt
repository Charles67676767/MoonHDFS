///|
pub async fn Client::mkdir(
  self : Client,
  path : String,
  recursive~ : Bool = false,
  permission~ : UInt32 = 493U,
) -> Unit {
  if !@namenode.boolean_result(
      self.call("mkdirs", @namenode.mkdir_request(path, recursive, permission)),
    ) {
    raise @wire.Malformed("NameNode refused directory creation")
  }
}

///|
pub async fn Client::rename(
  self : Client,
  source : String,
  destination : String,
) -> Unit {
  self.call("rename2", @namenode.rename_request(source, destination)) |> ignore
}

///|
pub async fn Client::delete(
  self : Client,
  path : String,
  recursive~ : Bool = false,
) -> Bool {
  @namenode.boolean_result(
    self.call("delete", @namenode.delete_request(path, recursive)),
  )
}
