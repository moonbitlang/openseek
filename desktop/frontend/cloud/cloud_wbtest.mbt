///|
test "Cloud history reads message metadata without unused IDs or outcomes" {
  let history = decode_history({
    "session": { "events": [] },
    "messages": [
      {
        "task_id": "task-a",
        "kind": "user",
        "data": { "content": "hello" },
        "created_at": 1234,
      },
    ],
    "generating": false,
  })
  assert_eq(history.messages[0].task_id, "task-a")
  assert_eq(history.messages[0].created_at, 1234)
  let event = decode_event({
    "session_id": "session-a",
    "task_id": "task-b",
    "seq": 1,
    "kind": "assistant_message",
    "data": { "content": "您好" },
  })
  assert_eq(event.seq, 1)
  assert_eq(event.task_id, "task-b")
  let invalid = try {
    ignore(
      decode_history({
        "session": { "events": [] },
        "messages": [],
        "generating": "false",
        "outcome": null,
      }),
    )
    false
  } catch {
    _ => true
  }
  assert_true(invalid)
}

///|
test "SSE dispatches only complete events and preserves multiline data" {
  let parser = @cloud_client.SseParser::new()
  assert_true(parser.line(": keepalive") is None)
  assert_true(parser.line("event: assistant_message\r") is None)
  assert_true(parser.line("data: {\"content\":\"您好 🌙\",\r") is None)
  assert_true(parser.line("data: \"ok\":true}\r") is None)
  assert_eq(
    parser.line("\r"),
    Some(("assistant_message", "{\"content\":\"您好 🌙\",\n\"ok\":true}")),
  )
  assert_true(parser.line("") is None)
}

///|
test "Cloud list preserves nullable and long backend titles" {
  let title = "A backend title that must remain complete even when the sidebar displays an ellipsis instead of the whole sentence"
  let sessions = decode_sessions({
    "sessions": [
      { "id": "empty", "title": null, "updated_at": 1, "generating": false },
      {
        "id": "titled",
        "title": Json(title),
        "updated_at": 2,
        "generating": true,
      },
    ],
  })
  assert_true(sessions[0].title is None)
  assert_eq(sessions[1].title, Some(title))
}

///|
fn live_test_session() -> Session {
  {
    id: "session",
    title: None,
    updated_at: None,
    github_resource: None,
    pull_requests: [],
    generating: false,
    archived: false,
    approval: "ask",
    model: @deepseek.V4Flash,
    thinking: @protocol.ThinkingHigh,
  }
}

///|
test "Busy cannot allow another send before authoritative history recovers" {
  let emit : @cmd.Emit[Msg] = _ => @cmd.none
  let state = {
    ..State::empty(),
    user_id: Some("user"),
    epoch: 1,
    sessions: [live_test_session()],
  }
  let (opened, _, _) = update(
    state,
    Open("session"),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  let request = opened.conversations["session"].request
  let (loaded, _, _) = update(
    opened,
    Loaded(1, "session", request, {
      prediction: None,
      session: native_document([]),
      etag: None,
      offset: None,
      messages: [],
      generating: false,
    }),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  let loaded = loaded.replace("session", {
    ..loaded.conversations["session"],
    last_seq: Some(0),
  })
  let owner = @interop.Cloud(account="user", session="session")
  let draft : @composer.Draft = { task: "question", images: [], mentions: [], }
  let (sending, _, _) = update(
    loaded,
    Submit(owner, draft),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  let (busy, _, _) = update(
    sending,
    SendFailed(1, "session", sending.sequence, Busy),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  let (failed, _, _) = update(
    busy,
    LoadFailed(1, "session", busy.sequence, Http(503)),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  let (blocked, _, _) = update(
    failed,
    Submit(owner, draft),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(blocked.conversations["session"].history_required)
  assert_false(blocked.conversations["session"].sending)
  assert_eq(blocked.sequence, failed.sequence)
  let (recovered, _, _) = update(
    blocked,
    Loaded(1, "session", blocked.sequence, {
      prediction: None,
      session: native_document([]),
      etag: None,
      offset: None,
      messages: [],
      generating: false,
    }),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  let (accepted, _, _) = update(
    recovered,
    Submit(owner, draft),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(accepted.conversations["session"].sending)
}

///|
test "history recovery clears a send error only when the pending submission was admitted" {
  let emit : @cmd.Emit[Msg] = _ => @cmd.none
  let errors : Array[Failure] = [Http(422), Unreachable]
  for error in errors {
    for admitted in [false, true] {
      let state = {
        ..State::empty(),
        user_id: Some("user"),
        epoch: 1,
        sessions: [live_test_session()],
        conversations: Map([
          (
            "session",
            {
              ..Conversation::empty(),
              loading: false,
              history_required: false,
              last_seq: Some(0),
            },
          ),
        ]),
      }
      let owner = @interop.Cloud(account="user", session="session")
      let draft : @composer.Draft = { task: "hello", images: [], mentions: [], }
      let (sending, _, _) = update(
        state,
        Submit(owner, draft),
        emit,
        token="ts_fixture",
        navigation=0,
      )
      let (failed, _, _) = update(
        sending,
        SendFailed(1, "session", sending.sequence, error),
        emit,
        token="ts_fixture",
        navigation=0,
      )
      let history : History = {
        prediction: None,
        session: native_document([]),
        etag: None,
        offset: None,
        messages: if admitted {
          [
            {
              task_id: "new-task",
              kind: "user",
              data: { "content": "hello" },
              engine_sequence: None,
              created_at: 100,
            },
          ]
        } else {
          []
        },
        generating: false,
      }
      let (recovered, _, _) = update(
        failed,
        Loaded(1, "session", failed.sequence, history),
        emit,
        token="ts_fixture",
        navigation=0,
      )
      let conversation = recovered.conversations["session"]
      assert_true(
        conversation.pending is None && !conversation.history_required,
      )
      assert_eq(conversation.submission_sequence, if admitted { 1 } else { 0 })
      let expected_notice = if admitted {
        None
      } else {
        Some(Notice::Failure(error))
      }
      assert_true(conversation.notice == expected_notice)
      assert_true(
        conversation.items(English).any(item => item.kind is Failure(_)) ==
        !admitted,
      )
      let (retry, _, _) = update(
        recovered,
        Submit(owner, draft),
        emit,
        token="ts_fixture",
        navigation=0,
      )
      assert_true(retry.conversations["session"].sending)
      assert_true(retry.conversations["session"].notice is None)
    }
  }
}

///|
test "Cloud text previews stay response-scoped and terminal events fence late deltas" {
  let emit : @cmd.Emit[Msg] = _ => @cmd.none
  let state = {
    ..State::empty(),
    user_id: Some("user"),
    epoch: 1,
    sessions: [live_test_session()],
    conversations: Map([
      (
        "session",
        {
          ..Conversation::empty(),
          loading: false,
          history_required: false,
          last_seq: Some(0),
        },
      ),
    ]),
  }
  let owner = @interop.Cloud(account="user", session="session")
  let (sending, _, _) = update(
    state,
    Submit(owner, { task: "hello", images: [], mentions: [], }),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  let advance = (state : State, seq : Int32, kind : String, data : Json) => {
    state.progress_test_event(seq, kind, data)
  }

  let started = advance(sending, 1, "task_started", {})
  let first = advance(started, 2, "assistant_delta", { "content": "你" })
  let second = advance(first, 3, "assistant_delta", { "content": "好 🌙" })
  assert_eq(first.conversations["session"].live.response, Some("你"))
  assert_eq(second.conversations["session"].live.response, Some("你好 🌙"))
  assert_eq(
    first.conversations["session"].document.events.unwrap_or([]).length(),
    second.conversations["session"].document.events.unwrap_or([]).length(),
  )
  let full = advance(second, 4, "assistant_message", {
    "content": "你好 🌙",
  })
  assert_true(full.conversations["session"].live.response is None)
  let full = metadata_update(
    full,
    Loaded(1, "session", full.conversations["session"].request, {
      prediction: None,
      generating: true,
      session: native_document([
        { "kind": "user", "payload": { "content": "hello" } },
        { "kind": "assistant", "payload": { "content": "你好 🌙" } },
      ]),
      etag: None,
      offset: None,
      messages: [
        {
          task_id: "task",
          kind: "user",
          data: { "content": "hello" },
          engine_sequence: Some(1),
          created_at: 1,
        },
        {
          task_id: "task",
          kind: "assistant_message",
          data: { "content": "你好 🌙" },
          engine_sequence: None,
          created_at: 2,
        },
      ],
    }),
  )
  assert_true(
    full.conversations["session"].items(English)[1].kind
    is Assistant(prose=Some("你好 🌙"), ..),
  )
  let tool = advance(full, 5, "tool_call", {
    "id": "call",
    "name": "read",
    "arguments": "{}",
  })
  let result = advance(tool, 6, "tool_result", {
    "tool_call_id": "call",
    "tool_name": "read",
    "content": "ok",
    "is_error": false,
  })
  let unfinished = advance(result, 7, "assistant_delta", {
    "content": "unfinished step",
  })
  let step = advance(unfinished, 8, "step", { "step": 2 })
  assert_true(step.conversations["session"].live.response is None)
  assert_eq(
    step.conversations["session"].document.events.unwrap_or([]).length(),
    unfinished.conversations["session"].document.events.unwrap_or([]).length(),
  )
  let failed_attempt = advance(step, 9, "assistant_delta", {
    "content": "discarded",
  })
  let retry = advance(failed_attempt, 10, "stream_retry", {
    "attempt": 2,
    "max_attempts": 3,
    "reason": "fixture",
  })
  assert_true(retry.conversations["session"].live.response is None)
  let replacement = advance(retry, 11, "assistant_delta", {
    "content": "replacement",
  })
  assert_eq(
    replacement.conversations["session"].live.response,
    Some("replacement"),
  )
  let completed = advance(replacement, 12, "assistant_message", {
    "content": "replacement",
  })
  let ended = advance(completed, 13, "task_finished", {
    "status": "completed",
    "result": { "output": { "answer": "replacement" } },
  })
  assert_true(ended.conversations["session"].live.response is None)
  let late = advance(ended, 14, "assistant_delta", { "content": "late" })
  assert_false(late.conversations["session"].generating)
  assert_true(late.conversations["session"].live.response is None)
  let stream = StreamLease::new()
  let observing = replacement.replace("session", {
    ..replacement.conversations["session"],
    stream: Some(stream),
  })
  let (disconnected, _, _) = update(
    observing,
    WatchEnded(1, "session", stream, Some(Unreachable)),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(disconnected.conversations["session"].live.response is None)
}

///|
test "desktop Cloud sending waits for client MCP readiness and fences old sockets" {
  let base = controls_fixture()
  let base = { ..base, client_tools: true, }
  let original = base.conversations["session"]
  let outgoing : PendingCommand = {
    request: base.sequence + 1,
    input: Prompt(
      draft={ task: "Hello", mentions: [], images: [], },
      attachments=[],
      content=@wire.Content([Text("Hello")]),
    ),
  }
  let conversation = {
    ..original,
    last_seq: Some(1),
    outgoing: Some(outgoing),
  }
  let state = base.replace("session", conversation)
  let emit : @cmd.Emit[Msg] = _ => @cmd.none
  let (held, _) = state.send_pending("session", Some("token"), emit)
  assert_true(held.conversations["session"].outgoing is Some(_))
  assert_false(held.conversations["session"].sending)
  let (ready, _, _) = update(
    state,
    ClientToolsReady(state.epoch, "session", true),
    emit,
    token="token",
    navigation=0,
    client_tools=true,
  )
  assert_true(ready.conversations["session"].outgoing is None)
  assert_true(ready.conversations["session"].sending)
  let (stale, _, _) = update(
    state,
    ClientToolsReady(state.epoch - 1, "session", true),
    emit,
    token="token",
    navigation=0,
    client_tools=true,
  )
  assert_true(stale == state)
}

///|
test "Cloud list refresh tracks in-flight state, cooldown timestamps, and pending deletions" {
  let emit : @cmd.Emit[Msg] = _ => @cmd.none
  let initial = {
    ..State::empty(),
    user_id: Some("user"),
    epoch: 2,
    sessions: [live_test_session()],
  }
  assert_false(initial.is_refreshing())
  // Foreground refresh enters Refreshing (not Retrying) and skips duplicates.
  let (refreshing, _, _) = update(
    initial,
    ForegroundRefresh(now_ms=1000.0),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(refreshing.list_status is Refreshing)
  assert_true(refreshing.is_refreshing())
  let (skipped_fg, _, _) = update(
    refreshing,
    ForegroundRefresh(now_ms=10_000.0),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(skipped_fg == refreshing)
  // Explicit Refresh fences an in-flight foreground refresh (e.g. after
  // SessionImport or GitHub import creation) without needing a separate msg.
  let (fenced, _, _) = update(
    refreshing,
    Refresh,
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(fenced.list_request > refreshing.list_request)
  assert_true(fenced.list_status is Refreshing)
  // Settling a list records the completion timestamp; foreground refreshes
  // within 5s are throttled, and elapsed time >= 5s (or clock rewind) resumes
  // without relying on a timer callback.
  let (listed, _, _) = update(
    fenced,
    Listed(
      2,
      fenced.list_request,
      initial.sessions,
      allow_shell=false,
      at_ms=10_000.0,
    ),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(listed.list_status is Idle)
  assert_false(listed.is_refreshing())
  assert_eq(listed.list_listed_at_ms, Some(10_000.0))
  let (throttled, _, _) = update(
    listed,
    ForegroundRefresh(now_ms=14_999.0),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(throttled == listed)
  let (elapsed, _, _) = update(
    listed,
    ForegroundRefresh(now_ms=15_000.0),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(elapsed.list_status is Refreshing)
  assert_true(elapsed.list_request > listed.list_request)
  let (rewound, _, _) = update(
    listed,
    ForegroundRefresh(now_ms=9_000.0),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(rewound.list_status is Refreshing)
  assert_true(rewound.list_request > listed.list_request)
  // Failure clears the cooldown timestamp and enters Failed; RetryList enters
  // Retrying and deduplicates repeated Retry clicks, while authoritative
  // Refresh (e.g. post-import) still fences an in-flight Retrying read.
  let (failed, _, _) = update(
    elapsed,
    ListFailed(2, elapsed.list_request, Unreachable),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(failed.list_status is Failed)
  assert_true(failed.list_listed_at_ms is None)
  let (retrying, _, _) = update(
    failed,
    RetryList,
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(retrying.list_status is Retrying)
  assert_true(retrying.is_refreshing())
  let (dup_retry, _, _) = update(
    retrying,
    RetryList,
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(dup_retry == retrying)
  let (fenced_retry, _, _) = update(
    retrying,
    Refresh,
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(fenced_retry.list_request > retrying.list_request)
  assert_true(fenced_retry.list_status is Retrying)
  // Foreground refreshes arriving during a pending deletion are deferred and
  // run once the last deletion settles, without interleaving Listed with Delete.
  let two_sessions = {
    ..listed,
    sessions: [live_test_session(), { ..live_test_session(), id: "session-b", }],
  }
  let (deleting_a, _, _) = update(
    two_sessions,
    Delete("session"),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  let (deleting_both, _, _) = update(
    deleting_a,
    Delete("session-b"),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  let req_a = deleting_both.deletions["session"]
  let req_b = deleting_both.deletions["session-b"]
  let (deferred_fg, _, _) = update(
    deleting_both,
    ForegroundRefresh(now_ms=20_000.0),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_eq(deferred_fg.list_request, deleting_both.list_request)
  assert_true(deferred_fg.foreground_refresh_pending)
  // Settling the first deletion while another is still pending keeps it deferred.
  let (one_left, _, _) = update(
    deferred_fg,
    Deleted(2, "session", req_a),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_eq(one_left.list_request, deferred_fg.list_request)
  assert_true(one_left.foreground_refresh_pending)
  // Settling the last deletion resumes the deferred refresh on Deleted, 404,
  // or transport failure, but never on Unauthorized.
  let (resumed_deleted, _, _) = update(
    one_left,
    Deleted(2, "session-b", req_b),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(resumed_deleted.list_request > one_left.list_request)
  assert_true(resumed_deleted.list_status is Refreshing)
  assert_false(resumed_deleted.foreground_refresh_pending)
  let (resumed_failed, _, _) = update(
    one_left,
    DeleteFailed(2, "session-b", req_b, Unreachable),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(resumed_failed.list_request > one_left.list_request)
  assert_true(resumed_failed.list_status is Refreshing)
  assert_false(resumed_failed.foreground_refresh_pending)
  let (unauth_failed, _, _) = update(
    one_left,
    DeleteFailed(2, "session-b", req_b, Unauthorized),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_eq(unauth_failed.list_request, one_left.list_request)
  assert_true(unauth_failed.needs_sign_in)
  // Starting a Delete while a foreground refresh is already in flight fences
  // the pre-delete list request and resumes it once the deletion completes.
  let pre_delete_list_req = elapsed.list_request
  let (fenced_delete, _, _) = update(
    elapsed,
    Delete("session"),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(fenced_delete.list_request > pre_delete_list_req)
  assert_true(fenced_delete.list_status is Idle)
  assert_true(fenced_delete.foreground_refresh_pending)
  let (ignored_stale, _, _) = update(
    fenced_delete,
    Listed(2, pre_delete_list_req, [], allow_shell=false, at_ms=20_000.0),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(ignored_stale == fenced_delete)
  let (done_fenced, _, _) = update(
    fenced_delete,
    Deleted(2, "session", fenced_delete.deletions["session"]),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(done_fenced.retired.contains("session"))
  assert_true(done_fenced.list_request > fenced_delete.list_request)
  assert_true(done_fenced.list_status is Refreshing)
  assert_false(done_fenced.foreground_refresh_pending)
  // RetryList during a pending deletion stays deferred instead of preempting
  // the DELETE, and a 404 history failure that forgets the deleting session
  // still resumes the deferred refresh.
  let (fenced_retry_delete, _, _) = update(
    retrying,
    Delete("session"),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(fenced_retry_delete.list_status is Failed)
  assert_true(fenced_retry_delete.foreground_refresh_pending)
  let (deferred_retry, _, _) = update(
    fenced_retry_delete,
    RetryList,
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_eq(deferred_retry.list_request, fenced_retry_delete.list_request)
  assert_true(deferred_retry.foreground_refresh_pending)
  let with_history = {
    ..fenced_delete,
    conversations: Map([
      (
        "session",
        { ..Conversation::empty(), request: 99, history_reading: true, },
      ),
    ]),
  }
  let (resumed_by_404, _, _) = update(
    with_history,
    LoadFailed(2, "session", 99, Http(404)),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(resumed_by_404.retired.contains("session"))
  assert_true(resumed_by_404.list_request > with_history.list_request)
  assert_true(resumed_by_404.list_status is Refreshing)
  assert_false(resumed_by_404.foreground_refresh_pending)
}
