///|
test "invalid resource budgets are rejected" {
  let rejected = try {
    @wire.Limits::new(max_message_bytes=0) |> ignore
    false
  } catch {
    @wire.Malformed(_) => true
    _ => false
  }
  assert_true(rejected)
  let inconsistent = try {
    @wire.Limits::new(max_message_bytes=8, max_field_bytes=9) |> ignore
    false
  } catch {
    @wire.Malformed(_) => true
    _ => false
  }
  assert_true(inconsistent)
}

///|
test "message budget rejects oversized and negative input" {
  let limits = @wire.Limits::new(max_message_bytes=8, max_field_bytes=4)
  limits.check_message(8)
  assert_true(
    try {
      limits.check_message(9)
      false
    } catch {
      @wire.LimitExceeded(_) => true
      _ => false
    },
  )
  assert_true(
    try {
      limits.check_message(-1)
      false
    } catch {
      @wire.Malformed(_) => true
      _ => false
    },
  )
}
