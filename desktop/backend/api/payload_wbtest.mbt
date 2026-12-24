///|
test "session move payload has one canonical id" {
  let payload : @protocol.SessionPayload = @json.from_json({
    "session": "  s-canonical  ",
  })
  assert_eq(payload.canonical_session(), "s-canonical")
}
