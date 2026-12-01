///|
test "filesystem mutations use explicit non-overwriting and recursion flags" {
  let fields = @wire.decode_fields(@namenode.rename_request("/a", "/b"))
  assert_eq(fields[2].boolean(), false)
  let fields = @wire.decode_fields(@namenode.delete_request("/a", false))
  assert_eq(fields[1].boolean(), false)
  assert_eq(@namenode.boolean_result(b"\x08\x00"), false)
  assert_true(
    try {
      @namenode.boolean_result(b"") |> ignore
      false
    } catch {
      @wire.Malformed(_) => true
      _ => false
    },
  )
}

///|
test "create rejects invalid replication and block alignment before mutation" {
  for (replicas, size) in [(0U, 512UL), (1U, 513UL), (65536U, 512UL)] {
    assert_true(
      try {
        @namenode.create_request("/x", "client", false, replicas, size, 420U)
        |> ignore
        false
      } catch {
        @wire.Malformed(_) => true
        _ => false
      },
    )
  }
}
