///|
test "start and steer payloads preserve submission ids" {
  let start : @protocol.StartPayload = @json.from_json({
    "task": "hello",
    "images": [],
    "session": "s-start",
    "workspace": "/project",
    "submission_id": "submission-start",
    "thinking": "high",
  })
  assert_eq(start.submission_id, Some("submission-start"))
  assert_eq(start.thinking, Some(ThinkingHigh))
  let steer : @protocol.SteerPayload = @json.from_json({
    "text": "more detail",
    "images": [],
    "run_id": "r1",
    "submission_id": "submission-steer",
  })
  assert_eq(steer.submission_id, Some("submission-steer"))
}

///|
test "start and steer payloads may omit submission ids" {
  let start : @protocol.StartPayload = @json.from_json({
    "task": "hello",
    "images": [],
    "session": "s-start",
    "workspace": "/project",
  })
  assert_true(start.submission_id is None)
  let steer : @protocol.SteerPayload = @json.from_json({
    "text": "more detail",
    "images": [],
  })
  assert_true(steer.submission_id is None)
}

///|
test "client-authored session roots are ignored" {
  let start : @protocol.StartPayload = @json.from_json({
    "task": "hello",
    "images": [],
    "session": "s-start",
    "workspace": "/project",
    "session_root": "/client/chosen/store",
  })
  assert_eq(start.session, "s-start")
  assert_eq(start.workspace, "/project")
  let compact : @protocol.SessionCommandSettings = @json.from_json({
    "session": "s-compact",
    "workspace": "/project",
    "session_root": "/client/chosen/store",
  })
  assert_eq(compact.session, "s-compact")
  assert_eq(compact.workspace, "/project")
}

///|
test "start payload requires a session" {
  let decoded : @protocol.StartPayload? = Some(
    @json.from_json({ "task": "hello", "images": [], "workspace": "/project" }),
  ) catch {
    _ => None
  }
  assert_true(decoded is None)
}
