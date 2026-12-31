///|
fn command_draft() -> State {
  metadata_update(
    { ..State::empty(), user_id: Some("account"), epoch: 1, },
    Create,
  )
}

///|
test "worktree availability requires a boolean and ignores unrelated fields" {
  let reply : WorktreeAvailabilityReply = @json.from_json({
    "can_create": false,
    "worktrees": [],
  })
  assert_false(reply.can_create)
  let invalid : Array[Json] = [
    { "worktrees": [] },
    { "can_create": null },
    { "can_create": "false" },
  ]
  for json in invalid {
    try {
      let _ : WorktreeAvailabilityReply = @json.from_json(json)
      fail("malformed availability accepted")
    } catch {
      @json.JsonDecodeError(_) => ()
      error => raise error
    }
  }
}

///|
test "reselecting the same project refreshes availability without losing a worktree request" {
  let select = SetDestination(ExistingProject(@workspace.ProjectId("proj")))
  let first = metadata_update(command_draft(), select)
  let ready = metadata_update(
    first,
    WorktreeAvailability(1, first.sequence, Ok(true)),
  )
  let fresh = metadata_update(ready, ChooseWorktree(true))
  let checking = metadata_update(fresh, select)
  assert_true(checking.sequence > fresh.sequence)
  assert_eq(checking.draft_worktree_mode(), Some(true))
  assert_eq(ToJson::to_json(checking.creation.unwrap()), {
    "project_id": "proj",
    "worktree": true,
    "approval": "review",
    "creation_id": Json(fresh.creation.unwrap().creation_id),
  })
  let confirmed = metadata_update(
    checking,
    WorktreeAvailability(1, checking.sequence, Ok(true)),
  )
  assert_eq(confirmed.draft_worktree_mode(), Some(true))
  let again = metadata_update(confirmed, select)
  let unavailable = metadata_update(
    again,
    WorktreeAvailability(1, again.sequence, Ok(false)),
  )
  assert_eq(unavailable.draft_worktree_mode(), Some(true))
  let owner = unavailable.draft_identity().unwrap()
  for
    blocked in [
      checking,
      unavailable,
      metadata_update(
        again,
        WorktreeAvailability(1, again.sequence, Err(Unreachable)),
      ),
    ] {
    assert_false(blocked.can_send(owner.session()))
    let stopped = metadata_update(blocked, TerminalRequested(owner, None))
    assert_false(stopped.creating_session())
    assert_eq(
      ToJson::to_json(stopped.creation.unwrap()),
      ToJson::to_json(fresh.creation.unwrap()),
    )
  }
  let root = metadata_update(unavailable, ChooseWorktree(false))
  assert_eq(root.draft_worktree_mode(), None)
  assert_true(
    metadata_update(root, TerminalRequested(owner, None)).creating_session(),
  )
  assert_eq(
    metadata_update(root, ChooseWorktree(true)).draft_worktree_mode(),
    None,
  )
}

///|
test "rechecking a failed worktree request never retries in the project root" {
  let select = SetDestination(ExistingProject(@workspace.ProjectId("proj")))
  let first = metadata_update(command_draft(), select)
  let ready = metadata_update(
    first,
    WorktreeAvailability(1, first.sequence, Ok(true)),
  )
  let fresh = metadata_update(ready, ChooseWorktree(true))
  let shell : @composer.ShellCommand = { id: "shell", command: "pwd", }
  let send = TerminalRequested(fresh.draft_identity().unwrap(), Some(shell))
  let pending = metadata_update(fresh, send)
  let failed = metadata_update(
    pending,
    CreateFailed(1, pending.creation.unwrap().request, Unreachable),
  )
  let checking = metadata_update(failed, select)
  let offline = metadata_update(
    checking,
    WorktreeAvailability(1, checking.sequence, Err(Unreachable)),
  )
  assert_false(metadata_update(offline, send).creating_session())
  let retry = metadata_update(offline, select)
  let valid = metadata_update(
    retry,
    WorktreeAvailability(1, retry.sequence, Ok(true)),
  )
  let resent = metadata_update(valid, send)
  assert_true(resent.creating_session())
  let created = metadata_update(
    resent,
    Created(1, resent.creation.unwrap().request, "created"),
  )
  let row = created.sessions[0]
  assert_true(row.location.project_id() == Some(@workspace.ProjectId("proj")))
  assert_true(row.location is Unresolved(_))
  assert_false(created.can_launch("created"))
  assert_true(created.conversations["created"].outgoing is Some(_))
  let events : Array[Msg] = []
  let (blocked, _, _) = update(
    created,
    CheckoutLoaded(1, created.sequence, Err(Unreachable)),
    msg => {
      events.push(msg)
      @cmd.none
    },
    token="fixture",
    navigation=0,
  )
  assert_true(blocked.conversations["created"].outgoing is None)
  assert_true(
    events is [TerminalFailed(1, Some(failed_shell), WorktreeUnavailable)] &&
    failed_shell == shell,
  )
  let ready = metadata_update(
    created,
    CheckoutLoaded(
      1,
      created.sequence,
      Ok([{ name: "wt-1", path: None, present: true, sessions: ["created"], }]),
    ),
  )
  assert_true(ready.can_launch("created"))
  assert_true(ready.conversations["created"].outgoing is None)
  assert_eq(
    ToJson::to_json(resent.creation.unwrap()),
    ToJson::to_json(fresh.creation.unwrap()),
  )
  let probe = metadata_update(ready, select)
  let lost = metadata_update(
    probe,
    WorktreeAvailability(1, probe.sequence, Err(Unreachable)),
  )
  assert_eq(
    metadata_update(lost, ChooseWorktree(true)).draft_worktree_mode(),
    None,
  )
}

///|
test "project selection and independent creation send exclusive destinations" {
  let id = @workspace.ProjectId("proj")
  let draft = metadata_update(
    command_draft(),
    SetDestination(ExistingProject(id)),
  )
  let creation = draft.creation.unwrap()
  assert_eq(ToJson::to_json(creation), {
    "project_id": "proj",
    "approval": "review",
  })
  let pending = metadata_update(
    draft,
    TerminalRequested(draft.draft_identity().unwrap(), None),
  )
  let sent = metadata_update(
    pending,
    Created(1, pending.creation.unwrap().request, "new"),
  )
  assert_true(sent.sessions[0].location.project_id() == Some(id))
  let independent = metadata_update(draft, SetDestination(Independent))
  assert_eq(ToJson::to_json(independent.creation.unwrap()), {
    "approval": "review",
  })
}

///|
test "project catalog refreshes when the session ETag is unchanged" {
  let catalog = decode_projects({
    "projects": [{ "id": "proj", "name": "Renamed" }],
  })
  let state = {
    ..State::empty(),
    user_id: Some("account"),
    epoch: 3,
    list_request: 7,
  }
  let refresh = ListUnchanged(3, 7, projects=catalog, at_ms=1.0)
  let listed = metadata_update(state, refresh)
  assert_eq(listed.project_name(@workspace.ProjectId("proj")), Some("Renamed"))
  let late = metadata_update(
    listed,
    ListUnchanged(2, 7, projects=[], at_ms=2.0),
  )
  assert_true(late.projects == catalog)
}

///|
test "a project missing from a concurrent catalog read does not orphan its chats" {
  let project = @workspace.ProjectId("p")
  let rows = decode_sessions({
    "sessions": [
      {
        "id": "a",
        "title": "A",
        "project_id": "p",
        "updated_at": 1,
        "generating": false,
      },
    ],
  })
  assert_true(rows[0].location.project_id() == Some(project))
  let state = {
    ..State::empty(),
    user_id: Some("a"),
    epoch: 3,
    list_request: 7,
    sessions: rows,
    projects: [{ id: project, name: "Core", }],
  }
  for
    reply in [
      ListUnchanged(3, 7, projects=[], at_ms=1.0),
      Listed(3, 7, rows, projects=[], allow_shell=None, etag=None, at_ms=1.0),
    ] {
    let failed = metadata_update(state, reply)
    assert_true(failed.list_status is Failed)
    assert_true(failed.projects == state.projects && failed.sessions == rows)
  }
}

///|
test "terminal startup shares session creation without sending an engine command" {
  let blank = command_draft()
  let owner = blank.draft_identity().unwrap()
  let emitted : Array[Msg] = []
  let emit : @cmd.Emit[Msg] = @cmd.Emit(msg => {
    emitted.push(msg)
    @cmd.none
  })
  let (pending, _, _) = update(
    blank,
    TerminalRequested(owner, None),
    emit,
    token="fixture",
    navigation=0,
  )
  assert_true(pending.creating_session())
  let (duplicate, _, _) = update(
    pending,
    TerminalRequested(owner, None),
    emit,
    token="fixture",
    navigation=0,
  )
  assert_true(duplicate == pending)
  let request = pending.creation.unwrap().request
  let (created, _, selected) = update(
    pending,
    Created(1, request, "new-session"),
    emit,
    token="fixture",
    navigation=0,
  )
  assert_true(selected is Some(SessionCreated("new-session", select=true)))
  assert_true(created.conversations["new-session"].outgoing is None)
  assert_false(created.conversations["new-session"].sending)
  assert_false(created.conversations["new-session"].generating)
  assert_true(emitted is [TerminalReady(1, "new-session", None)])
}

///|
fn draft_action(state : State, action : @composer.Action) -> State {
  metadata_update(state, ControlAction(state.draft_identity().unwrap(), action))
}

///|
test "all native commands share deferred session creation and observation readiness" {
  for
    command in [
      @wire.Compact,
      @wire.GoalSet(text="Ship", auto=false),
      @wire.JobsSnapshot(request_id="jobs"),
    ] {
    let blank = command_draft()
    let owner = blank.draft_identity().unwrap()
    let submission : PendingCommand = {
      request: blank.sequence + 1,
      input: Native(command),
    }
    let (pending, _) = blank.submit_command(
      owner.session(),
      submission,
      _ => @cmd.none,
      "fixture",
      0,
    )
    let (duplicate, _) = pending.submit_command(
      owner.session(),
      submission,
      _ => @cmd.none,
      "fixture",
      0,
    )
    assert_true(duplicate == pending)
    let created = metadata_update(
      pending,
      Created(1, submission.request, "session"),
    )
    assert_true(
      created.conversations["session"].outgoing.unwrap().input ==
      Native(command),
    )
    assert_false(created.conversations.contains(owner.session()))
    assert_true(
      created.conversations["session"] == pending.conversations[owner.session()],
    )
    assert_false(created.conversations["session"].generating)
    assert_false(created.can_send("session"))
    assert_true(created.conversations["session"].needs_observation())
    assert_true(
      metadata_update(created, Open("session")).conversations["session"].outgoing
      is Some(_),
    )
    let (observing, stream) = watch_fixture(created)
    let control : ControlState = {
      active_task_id: None,
      status: Idle,
      paused: false,
      queue: [],
      steers: [],
      compacting: false,
      compact_queued: false,
      questions: None,
      approval: None,
    }
    let ready = watch_snapshot(observing, stream, None, 0, control)
    assert_true(ready.conversations["session"].outgoing is None)
    assert_true(watch_snapshot(ready, stream, None, 0, control) == ready)
    let disconnected = metadata_update(
      ready,
      WatchEnded(1, "session", stream, None),
    )
    assert_true(disconnected.conversations["session"].outgoing is None)
    let changed = metadata_update(pending, AccountChanged(Some("other")))
    assert_true(
      metadata_update(changed, Created(1, submission.request, "late")) ==
      changed,
    )
  }
}

///|
test "first goal creation failures restore the shared editor and retry only on explicit submission" {
  let blank = command_draft()
  let identity : @composer.Identity = {
    owner: blank.draft_identity().unwrap(),
    archive_generation: 0,
  }
  let editing = draft_action(blank, @composer.GoalEditStarted(identity~))
  assert_false(editing.creating_session())
  assert_eq(
    editing.conversations[identity.owner.session()].controls.input().draft,
    Some(""),
  )
  let action = @composer.GoalSubmitted(
    identity~,
    draft="Keep this goal",
    prompt_present=true,
  )
  let pending = draft_action(editing, action)
  let request = pending.creation.unwrap().request
  assert_true(draft_action(pending, action) == pending)
  let failed = metadata_update(pending, CreateFailed(1, request, Http(503)))
  assert_false(failed.creating_session())
  assert_eq(
    failed.conversations[identity.owner.session()].controls.input().draft,
    Some("Keep this goal"),
  )
  let retried = draft_action(failed, action)
  assert_true(retried.creation.unwrap().request > request)
  assert_true(metadata_update(retried, Created(1, request, "late")) == retried)
  let created = metadata_update(
    retried,
    Created(1, retried.creation.unwrap().request, "session"),
  )
  let (observing, stream) = watch_fixture(created)
  let ready = watch_snapshot(observing, stream, None, 0, {
    active_task_id: None,
    status: Idle,
    paused: false,
    queue: [],
    steers: [],
    compacting: false,
    compact_queued: false,
    questions: None,
    approval: None,
  })
  assert_true(ready.conversations["session"].controls.pending is Some(_))
  let applied = native_event(
    ready,
    stream,
    None,
    1,
    @wire.GoalUpdated(goal=Some("Keep this goal")),
  )
  assert_true(applied.conversations["session"].controls.pending is None)
  assert_false(applied.conversations["session"].generating)
}

///|
test "first compact remains pending through its pre-command snapshot and definite refusal" {
  let blank = command_draft()
  let identity : @composer.Identity = {
    owner: blank.draft_identity().unwrap(),
    archive_generation: 0,
  }
  let pending = draft_action(
    blank,
    @composer.SlashCommand(identity~, command="compact"),
  )
  let creation = pending.creation.unwrap()
  let failed = metadata_update(
    pending,
    CreateFailed(1, creation.request, Http(503)),
  )
  assert_true(
    failed.conversations[identity.owner.session()].controls.compact_request
    is None,
  )
  assert_false(failed.creating_session())
  let created = metadata_update(
    pending,
    Created(1, creation.request, "session"),
  )
  let (observing, stream) = watch_fixture(created)
  let ready = watch_snapshot(observing, stream, None, 0, {
    active_task_id: None,
    status: Idle,
    paused: false,
    queue: [],
    steers: [],
    compacting: false,
    compact_queued: false,
    questions: None,
    approval: None,
  })
  assert_eq(
    ready.conversations["session"].controls.compact_request,
    Some(creation.request.to_string()),
  )
  let refused = metadata_update(
    ready,
    CommandFinished(
      1,
      "session",
      creation.request.to_string(),
      @wire.Compact,
      Rejected("Nothing to compact"),
    ),
  )
  assert_false(refused.conversations["session"].controls.is_compacting())
  assert_true(refused.can_send("session"))
  assert_true(refused.creation is None)
}

///|
test "a first command waits for a new observer after a definitive observation failure" {
  let blank = command_draft()
  let owner = blank.draft_identity().unwrap()
  let request = blank.sequence + 1
  let (pending, _) = blank.submit_command(
    owner.session(),
    { request, input: Native(@wire.Compact), },
    _ => @cmd.none,
    "fixture",
    0,
  )
  let created = metadata_update(pending, Created(1, request, "session"))
  let (observing, stream) = watch_fixture(created)
  let failed = metadata_update(
    observing,
    WatchEnded(1, "session", stream, Some(Http(403))),
  )
  assert_true(failed.conversations["session"].watch_status is Disconnected)
  assert_true(failed.conversations["session"].outgoing is Some(_))
  let reopened = metadata_update(failed, Open("session"))
  assert_true(reopened.conversations["session"].watch_status is Watching)
  let loaded = metadata_update(
    reopened,
    Loaded(1, "session", reopened.conversations["session"].request, {
      prediction: None,
      session: native_document([]),
      etag: None,
      offset: None,
      messages: [],
      generating: false,
    }),
  )
  let (observing, stream) = watch_fixture(loaded)
  let ready = watch_snapshot(observing, stream, None, 0, {
    active_task_id: None,
    status: Idle,
    paused: false,
    queue: [],
    steers: [],
    compacting: false,
    compact_queued: false,
    questions: None,
    approval: None,
  })
  assert_true(ready.conversations["session"].outgoing is None)
  assert_true(ready.conversations["session"].watch_status is Watching)
}

///|
test "a project conversation keeps its worktree when the catalog reloads" {
  let root : Map[String, Json] = {
    "id": "a",
    "title": "A",
    "project_id": "p",
    "updated_at": 1,
    "generating": false,
  }
  let tree = root.copy()
  tree["worktree_id"] = "wt-1"
  let rows = decode_sessions({
    "sessions": [Json::object(root), Json::object(tree)],
  })
  let id = @workspace.ProjectId("p")
  assert_true(rows[0].location == Known(Project(id)))
  assert_true(
    rows[1].location == Known(Worktree(id, @workspace.WorktreeId("wt-1"))),
  )
  let state = { ..State::empty(), projects: [{ id, name: "Website", }], }
  let projects = Map([])
  for row in rows {
    let saved = state.cache_location(row).unwrap()
    let restored = cached_location(Some(@json.from_json(Json(saved))), projects)
    assert_true(restored == row.location)
  }
  assert_true(projects.get(id) is Some({ name: "Website", .. }))
  assert_true(
    cached_location(Some(Project("p", "Website")), projects) ==
    Unresolved(Some(id)),
  )
  assert_true(cached_location(None, projects) == Unresolved(None))
  // A legacy GitHub row without a project is not an independent chat.
  assert_true(
    decode_location({
      "github_resource": { "repo": "org/repo", "branch": "main" },
    }) ==
    Unresolved(None),
  )
  assert_true(cached_location(Some(Independent), projects) == Known(Standalone))
}

///|
test "an invalid Cloud worktree cannot become a standalone or project root" {
  let invalid : Array[Json] = [
    { "worktree_id": "wt-1" },
    { "project_id": "p", "worktree_id": "" },
    { "project_id": "p", "worktree_id": null },
    { "project_id": "p", "worktree_id": 3 },
  ]
  for item in invalid {
    try {
      ignore(decode_location(item))
      fail("invalid worktree accepted")
    } catch {
      @cloud_client.RequestError(Malformed) => ()
      error => raise error
    }
  }
}
