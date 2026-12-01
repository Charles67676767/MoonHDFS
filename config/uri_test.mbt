///|
test "explicit NameNode host port and default root" {
  let endpoint = @config.parse_uri("hdfs://namenode.example:9000/data/file")
  assert_eq(endpoint.host, "namenode.example")
  assert_eq(endpoint.port, 9000)
  assert_eq(endpoint.path, "/data/file")
  assert_eq(@config.parse_uri("hdfs://localhost").port, 8020)
  assert_eq(@config.parse_uri("hdfs://localhost").path, "/")
}

///|
test "IPv6 literals and percent-encoded UTF-8 paths" {
  let endpoint = @config.parse_uri("hdfs://[::1]:8020/%E7%9B%AE%E5%BD%95/a%20b")
  assert_eq(endpoint.host, "::1")
  assert_eq(endpoint.path, "/目录/a b")
  assert_eq(@config.parse_uri("hdfs://localhost/a%2520b").path, "/a%20b")
}

///|
test "ambiguous authorities credentials and invalid ports are rejected" {
  for
    input in [
      "http://localhost/", "hdfs:///path", "hdfs://user:password@host/", "hdfs://host:0/",
      "hdfs://host:65536/", "hdfs://host:-1/", "hdfs://host:/", "hdfs://::1/a", "hdfs://[::1/a",
      "hdfs://[localhost]/", "hdfs://host name/",
    ] {
    assert_true(
      try {
        @config.parse_uri(input) |> ignore
        false
      } catch {
        @config.InvalidUri(_) => true
      },
    )
  }
}

///|
test "invalid escapes control bytes and unsupported URI components fail" {
  for
    input in [
      "hdfs://host/%", "hdfs://host/%GG", "hdfs://host/%ff", "hdfs://host/%00", "hdfs://host/%0a",
      "hdfs://host/a?user=x", "hdfs://host/a#fragment",
    ] {
    assert_true(
      try {
        @config.parse_uri(input) |> ignore
        false
      } catch {
        @config.InvalidUri(_) => true
      },
    )
  }
}
