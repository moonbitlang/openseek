///|
test "window-local find_in_page codecs round-trip cleanly" {
  let req : @protocol.AppFindInPagePayload = {
    query: "MoonBit",
    forward: false,
    find_next: true,
  }
  let decoded_req : @protocol.AppFindInPagePayload = @json.from_json(
    req.to_json(),
  )
  assert_eq(decoded_req, req)

  let rep : @protocol.AppFindInPageReply = { request_id: 42, }
  let decoded_rep : @protocol.AppFindInPageReply = @json.from_json(
    rep.to_json(),
  )
  assert_eq(decoded_rep, rep)

  let stop : @protocol.AppStopFindInPagePayload = { clear_selection: true, }
  let decoded_stop : @protocol.AppStopFindInPagePayload = @json.from_json(
    stop.to_json(),
  )
  assert_eq(decoded_stop, stop)

  let found : @protocol.AppFoundInPagePayload = {
    request_id: 42,
    active_match_ordinal: 2,
    matches: 5,
    final_update: true,
  }
  let decoded_found : @protocol.AppFoundInPagePayload = @json.from_json(
    found.to_json(),
  )
  assert_eq(decoded_found, found)
}
