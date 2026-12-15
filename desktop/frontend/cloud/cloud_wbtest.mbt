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
test "Cloud foreground refresh runs only when idle, respects cooldown, and yields to mutations" {
  let emit : @cmd.Emit[Msg] = _ => @cmd.none
  let initial = {
    ..State::empty(),
    user_id: Some("user"),
    epoch: 2,
    sessions: [live_test_session()],
  }
  // Foreground refresh enters ForegroundRefreshing (not Retrying) and skips duplicates.
  let (refreshing, _, _) = update(
    initial,
    ForegroundRefresh(now_ms=1000.0),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(refreshing.list_status is ForegroundRefreshing)
  let (skipped_fg, _, _) = update(
    refreshing,
    ForegroundRefresh(now_ms=10_000.0),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(skipped_fg == refreshing)
  // Explicit Refresh fences an in-flight foreground refresh (e.g. after import).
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
  // within 5s are throttled, and elapsed time >= 5s (or clock rewind) resumes.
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
  assert_true(elapsed.list_status is ForegroundRefreshing)
  assert_true(elapsed.list_request > listed.list_request)
  let (rewound, _, _) = update(
    listed,
    ForegroundRefresh(now_ms=9_000.0),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(rewound.list_status is ForegroundRefreshing)
  assert_true(rewound.list_request > listed.list_request)
  // Failed lists stay Failed on foreground return (sidebar Retry handles retry).
  let (failed, _, _) = update(
    elapsed,
    ListFailed(2, elapsed.list_request, Unreachable),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(failed.list_status is Failed)
  assert_true(failed.list_listed_at_ms is None)
  let (skipped_failed, _, _) = update(
    failed,
    ForegroundRefresh(now_ms=30_000.0),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(skipped_failed == failed)
  // Foreground refresh skips when deletions, metadata saves, or drafts exist.
  let (deleting, _, _) = update(
    listed,
    Delete("session"),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  let (skipped_delete, _, _) = update(
    deleting,
    ForegroundRefresh(now_ms=20_000.0),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(skipped_delete == deleting)
  let (editing, _, _) = update(
    listed,
    Edit(account="user", session="session", edit=Rename("Renamed")),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  let (skipped_edit, _, _) = update(
    editing,
    ForegroundRefresh(now_ms=20_000.0),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(skipped_edit == editing)
  // A parked local draft (e.g. from /cloud) must not block foreground refresh,
  // while an active session creation in flight does skip it.
  let (drafted, _, _) = update(
    listed,
    Create,
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_false(drafted.creating_session())
  let (refreshed_with_draft, _, _) = update(
    drafted,
    ForegroundRefresh(now_ms=20_000.0),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(refreshed_with_draft.list_request > drafted.list_request)
  assert_true(refreshed_with_draft.list_status is ForegroundRefreshing)
  let (submitting_draft, _, _) = update(
    drafted,
    Submit(drafted.draft_identity().unwrap(), {
      task: "New prompt",
      images: [],
      mentions: [],
    }),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(submitting_draft.creating_session())
  let (skipped_create, _, _) = update(
    submitting_draft,
    ForegroundRefresh(now_ms=20_000.0),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(skipped_create == submitting_draft)
  // Starting Delete fences a best-effort ForegroundRefreshing read, but keeps
  // mandatory Refreshing reads (e.g. confirming another session's EditFailed).
  let pre_delete_req = elapsed.list_request
  let (fenced_delete, _, _) = update(
    elapsed,
    Delete("session"),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(fenced_delete.list_request > pre_delete_req)
  assert_true(fenced_delete.list_status is Idle)
  let (ignored_stale, _, _) = update(
    fenced_delete,
    Listed(2, pre_delete_req, [], allow_shell=false, at_ms=20_000.0),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(ignored_stale == fenced_delete)
  let two_sessions = {
    ..listed,
    sessions: [live_test_session(), { ..live_test_session(), id: "session-b", }],
  }
  let (mandatory_refresh, _, _) = update(
    two_sessions,
    Refresh,
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(mandatory_refresh.list_status is Refreshing)
  let (delete_keeps_mandatory, _, _) = update(
    mandatory_refresh,
    Delete("session-b"),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_eq(delete_keeps_mandatory.list_request, mandatory_refresh.list_request)
  assert_true(delete_keeps_mandatory.list_status is Refreshing)
}

///|
test "Cloud Listed revalidates loaded archived conversation when restored remotely" {
  let emit : @cmd.Emit[Msg] = _ => @cmd.none
  let pre_restore_request = 7
  let opened : Conversation = {
    ..Conversation::empty(),
    request: pre_restore_request,
    loading: false,
    history_reading: true,
    history_required: false,
    history_cached: true,
    history_etag: Some("etag-before-restore"),
    watch_status: Watching,
    last_seq: Some(5),
  }
  let archived_open : Session = { ..live_test_session(), archived: true, }
  let archived_unopened : Session = {
    ..live_test_session(),
    id: "unopened",
    archived: true,
  }
  let initial : State = {
    ..State::empty(),
    user_id: Some("fixture"),
    epoch: 2,
    sequence: pre_restore_request,
    sessions: [archived_open, archived_unopened],
    conversations: Map([("session", opened)]),
  }
  let (refreshing, _, _) = update(
    initial,
    ForegroundRefresh(now_ms=10_000.0),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  let (restored, _, _) = update(
    refreshing,
    Listed(
      2,
      refreshing.list_request,
      [
        { ..archived_open, archived: false, },
        { ..archived_unopened, archived: false, },
      ],
      allow_shell=false,
      at_ms=10_050.0,
    ),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_false(restored.is_archived("session"))
  assert_true(restored.conversations["session"].request > pre_restore_request)
  assert_true(restored.conversations["session"].history_reading)
  assert_true(restored.conversations["session"].history_required)
  assert_eq(restored.conversations["session"].last_seq, None)
  assert_false(restored.can_send("session"))
  // Unopened archived sessions are not loaded just because the catalog changed.
  assert_false(restored.conversations.contains("unopened"))
  // Settling the fresh watch baseline must NOT let a stale pre-restore read
  // or a native command (/compact) bypass or fence the restore revalidation.
  let stream = StreamLease::new()
  let (watched, _, _) = update(
    restored,
    WatchOpened(2, "session", stream),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  let watched = watch_snapshot(watched, stream, None, 6, {
    active_task_id: None,
    status: Idle,
    paused: false,
    queue: [],
    steers: [],
    compact_queued: false,
    compacting: false,
    questions: None,
    approval: None,
  })
  assert_false(watched.can_send("session"))
  let (after_stale_read, _, _) = update(
    watched,
    HistoryUnchanged(2, "session", pre_restore_request, "etag-before-restore"),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(after_stale_read == watched)
  assert_true(after_stale_read.conversations["session"].history_required)
  assert_false(after_stale_read.can_send("session"))
  let owner = @interop.Cloud(account="fixture", session="session")
  let (after_compact, _, _) = update(
    after_stale_read,
    ControlAction(
      owner,
      @composer.SlashCommand(identity=goal_identity(), command="compact"),
    ),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(after_compact == after_stale_read)
  assert_true(after_compact.conversations["session"].history_reading)
  assert_true(after_compact.conversations["session"].history_required)
  let (settled, _, _) = update(
    after_compact,
    HistoryUnchanged(
      2,
      "session",
      after_compact.conversations["session"].request,
      "etag-before-restore",
    ),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_false(settled.conversations["session"].history_reading)
  assert_false(settled.conversations["session"].history_required)
  assert_true(settled.can_send("session"))
}

///|
test "Cloud SessionTitleUpdated fences in-flight ForegroundRefreshing read" {
  let emit : @cmd.Emit[Msg] = _ => @cmd.none
  let (base, stream) = watch_fixture(controls_fixture())
  let base = {
    ..base,
    sessions: base.sessions.map(item => { ..item, title: Some("Old title"), }),
  }
  let watched = watch_snapshot(
    base,
    stream,
    Some("task"),
    1,
    base.conversations["session"].control.unwrap(),
  )
  let (fg, _, _) = update(
    watched,
    ForegroundRefresh(now_ms=10_000.0),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(fg.list_status is ForegroundRefreshing)
  let fg_req = fg.list_request
  let updated = native_event(
    fg,
    stream,
    Some("task"),
    2,
    @wire.SessionTitleUpdated(title="Fresh title"),
  )
  assert_eq(updated.sessions[0].title, Some("Fresh title"))
  assert_true(updated.list_request > fg_req)
  assert_true(updated.list_status is Idle)
  let (after_stale, _, _) = update(
    updated,
    Listed(
      updated.epoch,
      fg_req,
      base.sessions,
      allow_shell=false,
      at_ms=10_100.0,
    ),
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_eq(after_stale.sessions[0].title, Some("Fresh title"))
  // Mandatory Refreshing reads are not cancelled by a title update.
  let (mandatory, _, _) = update(
    updated,
    Refresh,
    emit,
    token="ts_fixture",
    navigation=0,
  )
  assert_true(mandatory.list_status is Refreshing)
  let after_second_title = native_event(
    mandatory,
    stream,
    Some("task"),
    3,
    @wire.SessionTitleUpdated(title="Newer title"),
  )
  assert_eq(after_second_title.list_request, mandatory.list_request)
  assert_true(after_second_title.list_status is Refreshing)
}
