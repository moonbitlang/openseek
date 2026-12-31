///|
fn control_snapshot_fixture() -> Json {
  {
    "session_id": "session",
    "task_id": "task",
    "seq": 3,
    "data": {
      "active_task_id": "task",
      "status": "running",
      "paused": false,
      "queue": [{ "id": "queued", "content": "next" }],
      "steers": [{ "submission_id": "steered", "status": "pending" }],
    },
  }
}

///|
test "Cloud control snapshots decode canonical queue and receipt state" {
  let fixture = control_snapshot_fixture()
  guard decode_control_event("control_state", fixture) is Snapshot(snapshot) else {
    fail("expected initial control snapshot without a kind field")
  }
  assert_eq(snapshot.session_id, "session")
  assert_eq(snapshot.task_id, Some("task"))
  assert_eq(snapshot.seq, 3)
  assert_true(snapshot.data.status is Running)
  assert_eq(snapshot.data.active_task_id, Some("task"))
  assert_false(snapshot.data.paused)
  assert_true(
    snapshot.data.queue ==
    [{ id: "queued", content: @wire.Content([Text("next")]), }],
  )
  assert_true(
    snapshot.data.steers == [{ submission_id: "steered", status: Pending, }],
  )
  let fields = match fixture {
    Object(fields) => fields.copy()
    _ => fail("object fixture")
  }
  fields["kind"] = Json("queue_changed")
  assert_true(
    decode_control_event("queue_changed", Json(fields)) == Snapshot(snapshot),
  )
  assert_true(
    decode_control_event("message", Json(fields)) == Snapshot(snapshot),
  )
  let fresh : ControlSnapshot = @json.from_json({
    "session_id": "session",
    "task_id": null,
    "seq": 0,
    "data": {
      "active_task_id": null,
      "status": "idle",
      "paused": false,
      "queue": [],
      "steers": [],
      "future": 1,
    },
  })
  assert_eq(fresh.task_id, None)
  assert_eq(fresh.seq, 0)
  assert_true(fresh.data.status is Idle && !fresh.data.paused)
  let stopping : ControlRunStatus = @json.from_json(Json("stopping"))
  assert_true(stopping is Stopping)
  for
    (status, expected) in [
      ("pending", Pending),
      ("applied", Applied),
      ("dropped", Dropped),
      ("unknown", Unknown),
    ] {
    let parsed : SteerStatus = @json.from_json(Json(status))
    assert_true(parsed == expected)
  }
}

///|
test "Cloud control snapshots reject absent null and malformed required fields" {
  let fixture = control_snapshot_fixture()
  guard fixture is Object(fields) else { fail("object fixture") }
  let invalid : Array[Json] = [null, Json("invalid"), {}]
  for key in ["session_id", "task_id", "seq", "data"] {
    let missing = fields.copy()
    ignore(missing.remove(key))
    invalid.push(Json(missing))
    if key != "task_id" {
      let wrong = fields.copy()
      wrong[key] = null
      invalid.push(Json(wrong))
    }
  }
  for seq in [-1.0, 0.5, 2147483648.0] {
    let wrong = fields.copy()
    wrong["seq"] = Json(seq)
    invalid.push(Json(wrong.copy()))
  }
  guard fields["data"] is Object(data) else { fail("state fixture") }
  for key in ["active_task_id", "status", "paused", "queue", "steers"] {
    let missing = data.copy()
    ignore(missing.remove(key))
    let wrong = fields.copy()
    wrong["data"] = Json(missing)
    invalid.push(Json(wrong.copy()))
    let null_field = data.copy()
    null_field[key] = null
    if key != "active_task_id" {
      wrong["data"] = Json(null_field)
      invalid.push(Json(wrong.copy()))
    }
  }
  for
    invalid_state in [
      ("status", Json("complete")),
      ("paused", Json("false")),
      ("active_task_id", Json(1)),
      ("queue", ([{ "id": "q", "content": null }] : Json)),
      ("queue", ([{ "content": "missing id" }] : Json)),
      ("steers", ([{ "submission_id": "s", "status": "rejected" }] : Json)),
    ] {
    let wrong_data = data.copy()
    wrong_data[invalid_state.0] = invalid_state.1
    let wrong = fields.copy()
    wrong["data"] = Json(wrong_data)
    invalid.push(Json(wrong))
  }
  for json in invalid {
    let rejected = try {
      ignore(decode_control_event("control_state", json))
      false
    } catch {
      @cloud_client.RequestError(Malformed) => true
      _ => false
    }
    assert_true(rejected)
  }
  let event = decode_control_event("task_started", {
    "session_id": "session",
    "task_id": "next-task",
    "seq": 4,
    "kind": "task_started",
    "data": { "submission_id": "q", "previous_task_id": "task" },
  })
  assert_true(event is EngineEvent({ task_id: "next-task", seq: 4, .. }))
  let invalid_event = try {
    ignore(
      decode_control_event("task_started", {
        "session_id": "session",
        "task_id": "task",
        "seq": 0,
        "kind": "task_started",
        "data": {},
      }),
    )
    false
  } catch {
    @cloud_client.RequestError(Malformed) => true
    _ => false
  }
  assert_true(invalid_event)
}

///|
test "Cloud control snapshots carry the active task's permission question" {
  guard control_snapshot_fixture() is Object(fields) &&
    fields["data"] is Object(data) else {
    fail("object fixture")
  }
  let decode = (approval : Json?) => {
    let state = data.copy()
    if approval is Some(value) {
      state["approval"] = value
    }
    let snapshot = fields.copy()
    snapshot["data"] = Json(state)
    decode_control_event("control_state", Json(snapshot))
  }
  // Servers without approval support omit the field; null means none pending.
  assert_true(decode(None) is Snapshot({ data: { approval: None, .. }, .. }))
  assert_true(
    decode(Some(null)) is Snapshot({ data: { approval: None, .. }, .. }),
  )
  guard decode(
      Some({
        "id": "approval-1",
        "tool_name": "shell",
        "detail": "run rm -rf build",
        "body": null,
        "future": 1,
      }),
    )
    is Snapshot({ data: { approval: Some(question), .. }, .. }) else {
    fail("expected a pending question")
  }
  assert_true(
    question ==
    {
      id: "approval-1",
      tool_name: "shell",
      detail: "run rm -rf build",
      body: None,
    },
  )
  assert_true(
    decode(Some({ "id": "a", "tool_name": "shell", "detail": "d" }))
    is Snapshot({ data: { approval: Some({ body: None, .. }), .. }, .. }),
  )
  // A write question shows the file contents it would write, as Local does.
  assert_true(
    decode(
      Some({
        "id": "a",
        "tool_name": "write",
        "detail": "write notes.md",
        "body": ({ "path": "notes.md", "content": "hello" } : Json).stringify(),
      }),
    )
    is Snapshot(
      { data: { approval: Some({ body: Some("hello"), .. }), .. }, .. },
    ),
  )
  for
    malformed in [
      Json("approval-1"),
      ({ "tool_name": "shell", "detail": "d" } : Json),
      { "id": "a", "detail": "d" },
      { "id": "a", "tool_name": "shell" },
      { "id": 1, "tool_name": "shell", "detail": "d" },
      { "id": "a", "tool_name": "shell", "detail": "d", "body": 1 },
    ] {
    let rejected = try {
      ignore(decode(Some(malformed)))
      false
    } catch {
      @cloud_client.RequestError(Malformed) => true
      _ => false
    }
    assert_true(rejected)
  }
}

///|
// language = javascript
extern "js" fn mock_control_http(
  status : Int32,
  response : String,
  record : (String, String, String, String) -> Unit,
) -> () -> Unit =
  #| (status, response, record) => {
  #|   const previous = globalThis.fetch;
  #|   globalThis.fetch = async (url, options) => {
  #|     const body = options.body == null ? "" : await new Response(options.body).text();
  #|     record(String(url), options.method, new Headers(options.headers).get("Authorization") || "", body);
  #|     if (status < 0) throw new TypeError("offline");
  #|     return new Response(status === 204 ? null : response, {status});
  #|   };
  #|   return () => {globalThis.fetch = previous;};
  #| }

///|
async fn check_control_requests() -> Unit {
  let image = @wire.Image::from_base64(media_type="image/png", "iVBORw0KGgo=")
  let content = @wire.Content([Text("quoted text\n"), Image(image)])
  for
    (operation, endpoint, status, reply, expected) in [
      (
        Stop,
        "commands",
        202,
        ({ "accepted": true } : Json),
        ({ "task_id": "task", "command": { "command": "cancel" } } : Json),
      ),
      (
        Steer(submission_id="s", content~),
        "commands",
        202,
        { "accepted": true },
        {
          "task_id": "task",
          "command": {
            "command": "steer",
            "submission_id": "s",
            "content": content.to_json(),
          },
        },
      ),
      (
        QueueAdd(id="q", content~),
        "queue",
        200,
        { "accepted": true, "task_id": "task", "action": "add", "id": "q" },
        {
          "task_id": "task",
          "action": "add",
          "id": "q",
          "content": content.to_json(),
        },
      ),
      (
        QueueEdit(id="q", content~),
        "queue",
        200,
        { "accepted": true, "task_id": "task", "action": "edit", "id": "q" },
        {
          "task_id": "task",
          "action": "edit",
          "id": "q",
          "content": content.to_json(),
        },
      ),
      (
        QueueWithdraw(id="q"),
        "queue",
        200,
        { "accepted": true, "task_id": "task", "action": "withdraw", "id": "q" },
        { "task_id": "task", "action": "withdraw", "id": "q" },
      ),
      (
        QueueSteer(id="q"),
        "queue",
        200,
        { "accepted": true, "task_id": "task", "action": "steer", "id": "q" },
        { "task_id": "task", "action": "steer", "id": "q" },
      ),
      (
        Approve(id="approval-1", allow=false),
        "commands",
        202,
        { "accepted": true },
        {
          "task_id": "task",
          "command": {
            "command": "approval",
            "id": "approval-1",
            "allow": false,
          },
        },
      ),
    ] {
    let requests = []
    let restore = mock_control_http(status, reply.stringify(), (
      url,
      method_,
      auth,
      body,
    ) => requests.push((url, method_, auth, body)))
    defer restore()
    assert_true(control("fixture", "session/?", "task", operation) is Accepted)
    assert_eq(requests.length(), 1)
    let (url, method_, auth, body) = requests[0]
    assert_eq(url, cloud_origin + "/v1/sessions/session%2F%3F/" + endpoint)
    assert_eq(method_, "POST")
    assert_eq(auth, "Bearer fixture")
    assert_eq(@json.parse(body), expected)
  }
}

///|
async fn check_native_command_requests() -> Unit {
  let content = @wire.Content([Text("Keep\noriginal input")])
  for
    command in [
      @wire.Prompt(content~, submission_id=Some("prompt-1")),
      @wire.Steer(content~, submission_id=Some("steer-1")),
      @wire.Cancel,
      @wire.GoalSet(text="Ship the change", auto=false),
      @wire.GoalClear,
      @wire.Compact,
      @wire.ApprovalDecision(id="approval-1", allow=true),
    ] {
    let requests = []
    let restore = mock_control_http(202, "{\"accepted\":true}", (
      url,
      method_,
      auth,
      body,
    ) => requests.push((url, method_, auth, body)))
    defer restore()
    assert_true(send_command("token", "session/?", command) is Accepted)
    assert_true(
      send_command("token", "session/?", command, task_id="task") is Accepted,
    )
    assert_eq(requests.length(), 2)
    for request in requests {
      let query = if command is @wire.Prompt(..) {
        "?session_questions=true"
      } else {
        ""
      }
      assert_eq(
        request.0,
        cloud_origin + "/v1/sessions/session%2F%3F/commands" + query,
      )
      assert_eq(request.1, "POST")
      assert_eq(request.2, "Bearer token")
    }
    assert_eq(@json.parse(requests[0].3), { "command": command.to_json() })
    assert_eq(@json.parse(requests[1].3), {
      "command": command.to_json(),
      "task_id": "task",
    })
  }
  let scoped = []
  let restore = mock_control_http(202, "{\"accepted\":true}", (
    url,
    method_,
    auth,
    body,
  ) => scoped.push((url, method_, auth, body)))
  defer restore()
  assert_true(
    send_command(
      "token",
      "session/?",
      @wire.Prompt(content~, submission_id=None),
      client_id="client/1",
    )
    is Accepted,
  )
  assert_true(
    send_command(
      "token",
      "session/?",
      @wire.Cancel,
      task_id="task",
      client_id="client/1",
    )
    is Accepted,
  )
  assert_eq(
    scoped[0].0,
    cloud_origin +
    "/v1/sessions/session%2F%3F/commands?session_questions=true&client_id=client%2F1",
  )
  assert_eq(scoped[1].0, cloud_origin + "/v1/sessions/session%2F%3F/commands")
  let queued = []
  let restore_queue = mock_control_http(
    200,
    "{\"accepted\":true,\"task_id\":\"task\",\"action\":\"add\",\"id\":\"q\"}",
    (url, method_, auth, body) => queued.push((url, method_, auth, body)),
  )
  defer restore_queue()
  assert_true(
    control(
      "fixture",
      "session/?",
      "task",
      QueueAdd(id="q", content~),
      client_id="client/1",
    )
    is Accepted,
  )
  assert_true(
    control("fixture", "session/?", "task", QueueAdd(id="q", content~))
    is Accepted,
  )
  assert_eq(
    queued[0].0,
    cloud_origin + "/v1/sessions/session%2F%3F/queue?client_id=client%2F1",
  )
  assert_eq(queued[1].0, cloud_origin + "/v1/sessions/session%2F%3F/queue")
}

///|
async fn check_plain_command_refusals() -> Unit {
  for
    command in [
      @wire.GoalSet(text="Keep the goal", auto=false),
      @wire.GoalClear,
      @wire.Compact,
    ] {
    let mut calls = 0
    let restore = mock_control_http(
      409,
      "Cannot accept this command while compaction is pending.\n",
      (_, _, _, _) => calls += 1,
    )
    defer restore()
    assert_true(
      send_command("token", "session", command)
      is Rejected("Cannot accept this command while compaction is pending."),
    )
    assert_eq(calls, 1)
  }
}

///|
async fn check_control_failures() -> Unit {
  for
    (status, body, expected) in [
      (409, "task_not_running", Some(Rejected("task_not_running"))),
      (
        409,
        "{\"accepted\":false,\"error\":\"compaction_busy\"}",
        Some(Rejected("compaction_busy")),
      ),
      (202, "{\"accepted\":true}", Some(Accepted)),
      (202, "{\"accepted\":false,\"task_id\":\"task\"}", None),
      (409, "", Some(Rejected("HTTP 409"))),
      (202, "not JSON", None),
      (401, "{}", None),
      (500, "{}", None),
      (-1, "", None),
    ] {
    let restore = mock_control_http(status, body, (_, _, _, _) => ())
    defer restore()
    try control("fixture", "session", "task", Stop) catch {
      @cloud_client.RequestError(failure) => {
        assert_true(expected is None)
        assert_true(
          match (status, failure) {
            (401, Unauthorized) | (500, Http(500)) | (-1, Unreachable) => true
            (_, Malformed) => status == 202
            _ => false
          },
        )
      }
      error => fail("unexpected control error: \{error}")
    } noraise {
      result => assert_true(Some(result) == expected)
    }
  }
  for
    (operation, status, reply) in [
      (
        QueueWithdraw(id="q"),
        200,
        (
          {
            "accepted": true,
            "task_id": "task",
            "action": "withdraw",
            "id": "other",
          } : Json),
      ),
      (
        QueueSteer(id="q"),
        200,
        { "accepted": true, "task_id": "task", "action": "withdraw", "id": "q" },
      ),
    ] {
    let restore = mock_control_http(status, reply.stringify(), (_, _, _, _) => {
      ()
    })
    defer restore()
    let malformed = try {
      ignore(control("fixture", "session", "task", operation))
      false
    } catch {
      @cloud_client.RequestError(Malformed) => true
      _ => false
    }
    assert_true(malformed)
  }
}

///|
async fn check_control_state_requests() -> Unit {
  let fixture = control_snapshot_fixture()
  let expected : ControlSnapshot = @json.from_json(fixture)
  {
    let requests = []
    let restore = mock_control_http(200, fixture.stringify(), (
      url,
      method_,
      auth,
      _,
    ) => requests.push((url, method_, auth)))
    defer restore()
    assert_true(read_control("fixture", "session") == expected)
    assert_eq(requests, [
      (cloud_origin + "/v1/sessions/session/control", "GET", "Bearer fixture"),
    ])
    let rejected = try {
      ignore(read_control("fixture", "other"))
      false
    } catch {
      @cloud_client.RequestError(Malformed) => true
      _ => false
    }
    assert_true(rejected)
  }
  let body = "event: control_state\ndata: " +
    fixture.stringify() +
    "\n\nevent: engine_failed\ndata: {\"session_id\":\"session\",\"task_id\":null,\"seq\":4,\"kind\":\"engine_failed\",\"data\":{\"error\":\"Engine could not start\"}}\n\nevent: control_state\ndata: " +
    fixture.stringify() +
    "\n\nevent: task_finished\ndata: {\"session_id\":\"session\",\"task_id\":\"task\",\"seq\":4,\"kind\":\"task_finished\",\"data\":{}}\n\n"
  let requests = []
  let restore = mock_control_http(200, body, (url, method_, auth, _) => {
    requests.push((url, method_, auth))
  })
  defer restore()
  let stream = StreamLease::new()
  let events = []
  watch_control("fixture", "session", stream, event => events.push(event))
  assert_true(
    events
    is [
      Snapshot(snapshot),
      _,
      Snapshot(_),
      EngineEvent({ kind: "task_finished", .. }),
    ] &&
    snapshot == expected,
  )
  assert_eq(requests, [
    (cloud_origin + "/v1/sessions/session/events", "GET", "Bearer fixture"),
  ])
  assert_true(stream.active)
  stream.close()
  let wrong_session = StreamLease::new()
  defer wrong_session.close()
  let wrong_events = []
  let rejected = try {
    watch_control("fixture", "other", wrong_session, event => {
      wrong_events.push(event)
    })
    false
  } catch {
    @cloud_client.RequestError(Malformed) => true
    _ => false
  }
  assert_true(rejected)
  assert_true(wrong_events.is_empty())
  let ignored = StreamLease::new()
  ignored.close()
  watch_control("fixture", "session", ignored, event => events.push(event))
  assert_eq(requests.length(), 2)
}

///|
async test "Cloud control HTTP and SSE preserve operation and ownership contracts" {
  // All fetch substitutions stay sequential within one async test.
  check_native_command_requests()
  check_plain_command_refusals()
  check_control_requests()
  check_control_failures()
  check_control_state_requests()
  check_approval_mode_requests()
  check_worktree_requests()
  check_jobs_instance_not_running()
  check_jobs_snapshot_before_http_202()
  check_job_stop_result_ignores_unrelated_request_id()
}

///|
async fn check_worktree_requests() -> Unit {
  let missing = mock_control_http(409, "worktree unavailable", (_, _, _, _) => {
    ()
  })
  defer missing()
  let blocked = try {
    @cloud_client.prepare_attachment(
      "fixture",
      "session",
      @protocol.AttachmentBytes(name="notes.md", data_base64="AA=="),
    )
    |> ignore
    false
  } catch {
    @cloud_client.RequestError(WorktreeUnavailable) => true
    error => raise error
  }
  assert_true(blocked)
  let checkout : @protocol.CheckoutRemoval = {
    worktree: "wt-1",
    dirty_paths: ["draft"],
    dirty_path_count: 1,
  }
  let preview = mock_control_http(
    200,
    Json({ "checkout": checkout }).stringify(),
    (_, _, _, _) => (),
  )
  defer preview()
  assert_true(check_delete("fixture", "session") == Some(checkout))
  let conflict = mock_control_http(409, checkout.to_json().stringify(), (
    _,
    _,
    _,
    _,
  ) => ())
  defer conflict()
  let archive = try {
    edit_session("fixture", "session", Archive(true))
    None
  } catch {
    ArchiveConflict(refusal) => Some(refusal.dirty_paths)
    error => raise error
  }
  assert_true(archive == Some(["draft"]))
  let deletion = try {
    delete_session("fixture", "session", None)
    None
  } catch {
    DeleteConflict(found) => Some(found)
    error => raise error
  }
  assert_true(deletion == Some(checkout))
  let urls = []
  let restored = mock_control_http(204, "", (url, _, _, _) => urls.push(url))
  defer restored()
  edit_session("fixture", "session", Archive(true), force=true)
  delete_session("fixture", "session", Some(checkout))
  assert_eq(urls, [
    cloud_origin + "/v1/sessions/session?force=true",
    cloud_origin + "/v1/sessions/session?worktree=wt-1&force=true",
  ])
}

///|
/// The approval mode PATCH carries only the mode and reports a running turn.
async fn check_approval_mode_requests() -> Unit {
  let requests = []
  let restore_saved = mock_control_http(204, "", (url, method_, auth, body) => {
    requests.push((url, method_, auth, body))
  })
  defer restore_saved()
  edit_session("fixture", "session/?", SetApproval("review"))
  assert_eq(requests.length(), 1)
  let (url, method_, auth, body) = requests[0]
  assert_eq(url, cloud_origin + "/v1/sessions/session%2F%3F")
  assert_eq(method_, "PATCH")
  assert_eq(auth, "Bearer fixture")
  assert_eq(@json.parse(body), { "approval": "review" })
  let restore = mock_control_http(409, "", (_, _, _, _) => ())
  defer restore()
  let busy = try {
    edit_session("fixture", "session", SetApproval("ask"))
    false
  } catch {
    @cloud_client.RequestError(Http(409)) => true
    _ => false
  }
  assert_true(busy)
}
