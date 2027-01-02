///|
fn metadata_update(state : State, message : Msg) -> State {
  let (next, _, _) = update(
    state,
    message,
    _ => @cmd.none,
    token="fixture",
    navigation=0,
  )
  next
}

///|
fn State::checkout_reply(
  self : State,
  result : Result[Array[@interop.WorktreeRow], Failure],
  request~ : Int32 = self.sequence,
) -> State {
  metadata_update(self, CheckoutLoaded(self.epoch, request, result))
}

///|
fn shared_checkout_state() -> State {
  let initial = deletion_state()
  let row = {
    ..initial.sessions[0],
    location: Known(
      Worktree(@workspace.ProjectId("project"), @workspace.WorktreeId("wt-1")),
    ),
  }
  let tree : @interop.WorktreeRow = {
    name: "wt-1",
    present: true,
    path: None,
    sessions: ["a", "b"],
  }
  {
    ..initial,
    sessions: [row, { ..row, id: "b", }],
    worktrees: Map([
      (@workspace.ProjectId("project"), { rows: [tree], generation: 0, }),
    ]),
  }
}

///|
test "a checkout lost before send is rechecked without retrying the command" {
  let ready = shared_checkout_state()
  let tree = ready.worktrees[@workspace.ProjectId("project")].rows[0]
  let owner = @interop.Cloud(account="fixture", session="a")
  let sending = metadata_update(
    ready,
    Submit(owner, { task: "Draft", images: [], mentions: [], }),
  )
  assert_true(sending.conversations["a"].sending)
  let request = sending.conversations["a"].send_request
  let checking = metadata_update(
    sending,
    SendFailed(2, "a", request, WorktreeUnavailable),
  )
  assert_false(checking.can_launch("a"))
  assert_false(checking.can_launch("b"))
  let missing = checking.checkout_reply(Ok([{ ..tree, present: false, }]))
  assert_true(missing.checkout_missing("a"))
  assert_true(missing.checkout_missing("b"))
  let running = missing.replace("a", {
    ..missing.conversations["a"],
    shell_commands: [{ id: "shell", command: "sleep 30", }],
  })
  assert_false(running.can_edit("a", Archive(true)))
  assert_true(metadata_update(running, RepairWorktree("a")) == running)
  assert_true(missing.conversations["a"].outgoing is None)
  let repair = metadata_update(missing, RepairWorktree("a"))
  let unrelated = repair.checkout_reply(Ok([{ ..tree, sessions: ["b"], }]))
  assert_true(unrelated.checkout_missing("a"))
  let retry = repair.checkout_reply(Err(Unreachable))
  assert_true(retry.checkout_missing("a"))
  assert_true(
    metadata_update(retry, RepairWorktree("a")).sequence > retry.sequence,
  )
}

///|
test "a newer shared registry recovers a failed lookup and fences older replies" {
  let initial = shared_checkout_state()
  let rows = initial.worktrees[@workspace.ProjectId("project")].rows
  let earlier = metadata_update(initial, Open("a"))
  let later = metadata_update(earlier, Open("b"))
  let updated = later.checkout_reply(Ok(rows))
  let stale = updated.checkout_reply(
    Ok([{ ..rows[0], present: false, }]),
    request=earlier.sequence,
  )
  assert_true(stale.can_launch("a") && stale.can_launch("b"))
  let reading = metadata_update(stale, Open("a"))
  let failed = reading.checkout_reply(Ok([]))
  assert_false(failed.can_launch("a"))
  assert_false(failed.checkout_missing("a"))
  assert_true(failed.can_launch("b"))
  let recheck = metadata_update(failed, Open("b"))
  let recovered = recheck.checkout_reply(Ok(rows))
  assert_true(recovered.can_launch("a"))
}

///|
test "unknown location never grants a deep link permission to launch" {
  let initial = shared_checkout_state()
  let unlisted = { ..initial, sessions: [], }
  assert_false(unlisted.can_launch("a"))
  let cached = {
    ..unlisted,
    cached_sessions: [{ ..initial.sessions[0], location: Unresolved(None), }],
  }
  assert_false(cached.can_launch("a"))
  assert_false(cached.checkout_missing("a"))
}

///|
test "opening a session supersedes a background read and a repair supersedes both" {
  let state = shared_checkout_state()
  let row = state.worktrees[@workspace.ProjectId("project")].rows[0]
  let refresh = (s : State) => {
    s.load_checkout("a", Some("fixture"), _ => @cmd.none, reason=Refresh).0
  }
  let background = refresh(state)
  assert_true(background.can_launch("a"))
  let opened = metadata_update(background, Open("a"))
  assert_false(
    opened
    .checkout_reply(Ok([row]), request=background.sequence)
    .can_launch("a"),
  )
  let missing = opened.checkout_reply(Ok([{ ..row, present: false, }]))
  let checking = refresh(missing)
  let repaired = metadata_update(checking, RepairWorktree("a")).checkout_reply(
    Ok([row]),
  )
  assert_true(
    repaired.checkout_reply(Err(Unreachable), request=checking.sequence) ==
    repaired,
  )
  assert_true(repaired.can_launch("a"))
}

///|
test "an overlapping project read cannot hide a successful repair" {
  let state = shared_checkout_state()
  let row = state.worktrees[@workspace.ProjectId("project")].rows[0]
  let absent = Ok([{ ..row, present: false, }])
  let opening = metadata_update(state, Open("a"))
  let missing = opening.checkout_reply(absent)
  let repair = metadata_update(missing, RepairWorktree("a"))
  let another = metadata_update(repair, Open("b"))
  let older = another.checkout_reply(absent)
  let restored = older.checkout_reply(Ok([row]), request=repair.sequence)
  assert_true(restored.can_launch("a") && restored.can_launch("b"))
  let first = another.checkout_reply(Ok([row]), request=repair.sequence)
  let late = first.checkout_reply(absent, request=another.sequence)
  assert_true(late.can_launch("a") && late.can_launch("b"))
}

///|
test "a prompt waiting for client tools is returned to the draft when the checkout disappears" {
  let initial = shared_checkout_state()
  let (held, _, _) = update(
    initial,
    Submit(@interop.Cloud(account="fixture", session="a"), {
      task: "Draft",
      images: [],
      mentions: [],
    }),
    _ => @cmd.none,
    token="fixture",
    navigation=0,
    client_tools=true,
  )
  assert_true(held.conversations["a"].outgoing is Some(_))
  let tree = initial.worktrees[@workspace.ProjectId("project")].rows[0]
  let opening = metadata_update(held, Open("b"))
  let missing = opening.checkout_reply(Ok([{ ..tree, present: false, }]))
  assert_true(missing.conversations["a"].outgoing is None)
  let after = metadata_update(missing, ClientToolsReady(2, "a", true)).conversations["a"]
  assert_false(after.sending)
  assert_true(after.pending is None && after.outgoing is None)
}

///|
test "Cloud metadata codecs preserve false and reject malformed archive flags" {
  let base : Json = {
    "id": "a",
    "title": "A",
    "updated_at": 1,
    "generating": false,
  }
  assert_false(decode_sessions({ "sessions": [base] })[0].archived)
  for archived in [true, false] {
    let item : Json = {
      "id": "a",
      "title": "A",
      "updated_at": 1,
      "generating": false,
      "archived": Json(archived),
    }
    assert_eq(decode_sessions({ "sessions": [item] })[0].archived, archived)
    assert_eq(ToJson::to_json(SessionEdit::Archive(archived)), {
      "archived": Json(archived),
    })
  }
  assert_eq(ToJson::to_json(SessionEdit::Rename("Title")), { "title": "Title" })
  for invalid in [Json::null(), Json("false"), Json(0)] {
    let item : Json = {
      "id": "a",
      "title": "A",
      "updated_at": 1,
      "generating": false,
      "archived": invalid,
    }
    let failed = try {
      ignore(decode_sessions({ "sessions": [item] }))
      false
    } catch {
      _ => true
    }
    assert_true(failed)
  }
}

///|
test "metadata completion fences inventory reads issued before the PATCH completed" {
  let initial = { ..deletion_state(), list_etag: Some("original"), }
  let pending = metadata_update(
    initial,
    Edit(account="fixture", session="a", edit=Rename("  Manual title  ")),
  )
  assert_eq(pending.sessions[0].title, Some("A"))
  assert_false(pending.can_delete("a"))
  assert_false(pending.can_edit("a", Rename("another")))
  let refreshing = metadata_update(pending, Refresh)
  let old_list = refreshing.list_request
  let saved = metadata_update(
    refreshing,
    Edited(2, "a", pending.metadata_saves["a"].request),
  )
  assert_eq(saved.sessions[0].title, Some("Manual title"))
  assert_eq(saved.list_etag, None)
  assert_true(saved.metadata_saves.is_empty())
  assert_true(saved.list_request > old_list)
  let late = metadata_update(
    saved,
    Listed(
      2,
      old_list,
      initial.sessions,
      projects=[],
      allow_shell=Some(false),
      etag=None,
      at_ms=0.0,
    ),
  )
  assert_eq(late.sessions[0].title, Some("Manual title"))
  let current = metadata_update(
    saved,
    Listed(
      2,
      saved.list_request,
      saved.sessions,
      projects=[],
      allow_shell=Some(false),
      etag=None,
      at_ms=0.0,
    ),
  )
  assert_eq(current.sessions[0].title, Some("Manual title"))
}

///|
test "metadata responses are scoped to the save and account epoch" {
  let pending = metadata_update(
    deletion_state(),
    Edit(account="fixture", session="a", edit=Rename("Manual")),
  )
  let request = pending.metadata_saves["a"].request
  for
    reply in [
      Edited(1, "a", request),
      Edited(2, "a", request + 1),
      EditFailed(1, "a", request, Unauthorized),
    ] {
    assert_true(metadata_update(pending, reply) == pending)
  }
  let switched = metadata_update(pending, AccountChanged(Some("other")))
  assert_true(metadata_update(switched, Edited(2, "a", request)) == switched)
  assert_true(
    metadata_update(switched, EditFailed(2, "a", request, Unauthorized)) ==
    switched,
  )
  assert_true(switched.metadata_saves.is_empty())
  assert_false(switched.needs_sign_in)
}

///|
test "failed metadata keeps the saved values and permits a normal retry" {
  let errors : Array[Failure] = [Http(503), Busy, Unreachable, Unauthorized]
  for error in errors {
    let pending = metadata_update(
      deletion_state(),
      Edit(account="fixture", session="a", edit=Rename("Manual")),
    )
    let failed = metadata_update(
      pending,
      EditFailed(2, "a", pending.metadata_saves["a"].request, error),
    )
    assert_eq(failed.sessions[0].title, Some("A"))
    assert_false(failed.sessions[0].archived)
    assert_true(failed.metadata_saves.is_empty())
    assert_true(failed.can_edit("a", Rename("Retry")))
    assert_eq(failed.needs_sign_in, error is Unauthorized)
    assert_true(failed.notice is Some(_))
  }
}

///|
test "metadata 404 retires the missing session without late reply resurrection" {
  let pending = metadata_update(
    deletion_state(),
    Edit(account="fixture", session="a", edit=Rename("Manual")),
  )
  let request = pending.metadata_saves["a"].request
  let missing = metadata_update(pending, EditFailed(2, "a", request, Http(404)))
  assert_true(missing.sessions.is_empty())
  assert_true(missing.conversations.is_empty())
  assert_true(missing.metadata_saves.is_empty())
  assert_true(metadata_update(missing, Edited(2, "a", request)) == missing)
}

///|
test "metadata actions reject stale accounts, blank titles and pending deletions" {
  let initial = deletion_state()
  for
    message in [
      Edit(account="other", session="a", edit=Rename("Title")),
      Edit(account="fixture", session="a", edit=Rename("   ")),
      Edit(account="fixture", session="missing", edit=Rename("Title")),
    ] {
    assert_true(metadata_update(initial, message) == initial)
  }
  let deleting = metadata_update(initial, Delete("a", Confirm(None)))
  assert_true(
    metadata_update(
      deleting,
      Edit(account="fixture", session="a", edit=Rename("Title")),
    ) ==
    deleting,
  )
}

///|
test "archive and restore block sending until the owning PATCH completes" {
  let initial = deletion_state()
  let owner = @interop.Cloud(account="fixture", session="a")
  let draft : @composer.Draft = {
    task: "must not send",
    images: [],
    mentions: [],
  }
  assert_true(initial.can_send("a"))
  let unknown = { ..initial, sessions: [], }
  assert_false(unknown.can_send("a"))
  assert_true(metadata_update(unknown, Submit(owner, draft)) == unknown)
  let pending = metadata_update(
    initial,
    Edit(account="fixture", session="a", edit=Archive(true)),
  )
  assert_false(pending.can_send("a"))
  assert_true(metadata_update(pending, Submit(owner, draft)) == pending)
  assert_false(pending.is_archived("a"))
  let archived = metadata_update(
    pending,
    Edited(2, "a", pending.metadata_saves["a"].request),
  )
  assert_true(archived.is_archived("a"))
  assert_false(archived.can_send("a"))
  assert_true(metadata_update(archived, Submit(owner, draft)) == archived)
  assert_false(archived.can_edit("a", Rename("Archived name")))
  let old_list = archived.list_request
  let pending = metadata_update(
    archived,
    Edit(account="fixture", session="a", edit=Archive(false)),
  )
  assert_false(pending.can_send("a"))
  let restored = metadata_update(
    pending,
    Edited(2, "a", pending.metadata_saves["a"].request),
  )
  assert_false(restored.is_archived("a"))
  assert_true(restored.can_send("a"))
  let late = metadata_update(
    restored,
    Listed(
      2,
      old_list,
      archived.sessions,
      projects=[],
      allow_shell=Some(false),
      etag=None,
      at_ms=0.0,
    ),
  )
  assert_false(late.is_archived("a"))
  assert_true(late.retired.is_empty())
  assert_true(late.conversations.contains("a"))
}

///|
test "running conversations allow rename but reject archive and archive failure keeps the record live" {
  let initial = deletion_state()
  let running = {
    ..initial,
    sessions: initial.sessions.map(item => { ..item, generating: true, }),
  }
  assert_true(running.can_edit("a", Rename("Running name")))
  assert_false(running.can_edit("a", Archive(true)))
  assert_true(
    metadata_update(
      running,
      Edit(account="fixture", session="a", edit=Archive(true)),
    ) ==
    running,
  )
  let renaming = metadata_update(
    initial,
    Edit(account="fixture", session="a", edit=Rename("Title")),
  )
  assert_true(renaming.can_send("a"))
  let pending = metadata_update(
    initial,
    Edit(account="fixture", session="a", edit=Archive(true)),
  )
  let failed = metadata_update(
    pending,
    EditFailed(2, "a", pending.metadata_saves["a"].request, Http(409)),
  )
  assert_false(failed.is_archived("a"))
  assert_true(failed.can_send("a"))
  assert_false(failed.needs_sign_in)
}

///|
test "a completed archive wins over an earlier history response's running flag" {
  let pending = metadata_update(
    metadata_update(deletion_state(), Open("a")),
    Edit(account="fixture", session="a", edit=Archive(true)),
  )
  let old_history = Loaded(2, "a", pending.conversations["a"].request, {
    prediction: None,
    session: native_document([]),
    etag: None,
    offset: None,
    messages: [],
    generating: true,
  })
  let sending = metadata_update(
    deletion_state(),
    Submit(@interop.Cloud(account="fixture", session="a"), {
      task: "question",
      mentions: [],
      images: [],
    }),
  )
  let recovering = metadata_update(
    sending,
    SendFailed(2, "a", sending.conversations["a"].request, Unreachable),
  )
  let pending_recovery = metadata_update(
    recovering,
    Edit(account="fixture", session="a", edit=Archive(true)),
  )
  for
    state in [pending, metadata_update(pending, old_history), pending_recovery] {
    let old_history = Loaded(2, "a", state.conversations["a"].request, {
      prediction: None,
      session: native_document([]),
      etag: None,
      offset: None,
      messages: [],
      generating: true,
    })
    let archived = metadata_update(
      state,
      Edited(2, "a", state.metadata_saves["a"].request),
    )
    assert_true(archived.conversations["a"].history_reading)
    assert_eq(
      archived.conversations["a"].loading,
      !state.conversations["a"].history_cached,
    )
    assert_false(archived.sessions[0].generating)
    assert_false(archived.conversations["a"].generating)
    assert_true(archived.can_edit("a", Archive(false)))
    let late = metadata_update(archived, old_history)
    assert_false(late.sessions[0].generating)
    assert_false(late.conversations["a"].generating)
    assert_true(late.can_edit("a", Archive(false)))
    let restoring = metadata_update(
      archived,
      Edit(account="fixture", session="a", edit=Archive(false)),
    )
    let restored = metadata_update(
      restoring,
      Edited(2, "a", restoring.metadata_saves["a"].request),
    )
    let late = metadata_update(restored, old_history)
    assert_true(late == restored)
    assert_false(late.sessions[0].generating)
    assert_false(late.conversations["a"].generating)
    assert_true(
      late.conversations["a"].request != state.conversations["a"].request,
    )
    let ready = metadata_update(
      late,
      Loaded(2, "a", late.conversations["a"].request, {
        prediction: None,
        session: native_document([]),
        etag: None,
        offset: None,
        messages: [
          {
            task_id: "finished",
            kind: "assistant_message",
            data: { "content": "Final answer" },
            engine_sequence: None,
            created_at: 5,
          },
        ],
        generating: false,
      }),
    )
    let ready = ready.replace("a", {
      ..ready.conversations["a"],
      last_seq: Some(0),
    })
    assert_true(ready.can_send("a"))
    assert_eq(ready.conversations["a"].records[0].data, {
      "content": "Final answer",
    })
  }
}

///|
test "externally archived inventory fences pending history through restoration" {
  let opened = metadata_update(deletion_state(), Open("a"))
  let old_request = opened.conversations["a"].request
  let creating = metadata_update(opened, Create)
  let creating = metadata_update(
    creating,
    Submit(creating.draft_identity().unwrap(), {
      task: "First message",
      images: [],
      mentions: [],
    }),
  )
  let created = metadata_update(
    creating,
    Created(2, creating.creation.unwrap().request, "b"),
  )
  let sessions = created.sessions.map(session => {
    if session.id == "a" {
      { ..session, archived: true, generating: false, }
    } else {
      session
    }
  })
  let archived = metadata_update(
    created,
    Listed(
      2,
      created.list_request,
      sessions,
      projects=[],
      allow_shell=Some(false),
      etag=None,
      at_ms=0.0,
    ),
  )
  let old_history = Loaded(2, "a", old_request, {
    prediction: None,
    session: native_document([]),
    etag: None,
    offset: None,
    messages: [],
    generating: true,
  })
  assert_true(archived.is_archived("a"))
  assert_true(metadata_update(archived, old_history) == archived)
  assert_true(archived.can_edit("a", Archive(false)))
  let restoring = metadata_update(
    archived,
    Edit(account="fixture", session="a", edit=Archive(false)),
  )
  let restored = metadata_update(
    restoring,
    Edited(2, "a", restoring.metadata_saves["a"].request),
  )
  assert_false(restored.is_archived("a"))
  assert_true(metadata_update(restored, old_history) == restored)
  assert_true(restored.conversations["a"].request != old_request)
  let ready = metadata_update(
    restored,
    Loaded(2, "a", restored.conversations["a"].request, {
      prediction: None,
      session: native_document([]),
      etag: None,
      offset: None,
      messages: [],
      generating: false,
    }),
  )
  assert_false(ready.can_send("a"))
  let ready = ready.replace("a", {
    ..ready.conversations["a"],
    last_seq: Some(0),
  })
  assert_true(ready.can_send("a"))
  assert_false(
    ready.sessions.iter().find_first(item => item.id == "a").unwrap().generating,
  )
  let sending = metadata_update(
    deletion_state(),
    Submit(@interop.Cloud(account="fixture", session="a"), {
      task: "question",
      mentions: [],
      images: [],
    }),
  )
  let listing = metadata_update(sending, Refresh)
  let listed = metadata_update(
    listing,
    Listed(
      2,
      listing.list_request,
      listing.sessions.map(item => {
        ..item,
        archived: true,
        generating: false,
      }),
      projects=[],
      allow_shell=Some(false),
      etag=None,
      at_ms=0.0,
    ),
  )
  assert_eq(
    listed.conversations["a"].request,
    sending.conversations["a"].request,
  )
  let ended = metadata_update(
    listed,
    SendFailed(2, "a", sending.conversations["a"].request, Unreachable),
  )
  assert_false(ended.conversations["a"].sending)
  assert_true(ended.can_edit("a", Archive(false)))
}

///|
test "Cloud sessions decode their approval mode and treat an absent one as ask" {
  let base : Json = {
    "id": "a",
    "title": "A",
    "updated_at": 1,
    "generating": false,
  }
  assert_eq(decode_sessions({ "sessions": [base] })[0].approval, "ask")
  guard base is Object(fields) else { fail("object fixture") }
  for mode in ["ask", "review", "Future-mode"] {
    let item = fields.copy()
    item["approval"] = Json(mode)
    assert_eq(decode_sessions({ "sessions": [Json(item)] })[0].approval, mode)
    assert_eq(ToJson::to_json(SessionEdit::SetApproval(mode)), {
      "approval": Json(mode),
    })
  }
  for invalid in [Json::null(), Json(1)] {
    let item = fields.copy()
    item["approval"] = invalid
    let failed = try {
      ignore(decode_sessions({ "sessions": [Json(item)] }))
      false
    } catch {
      @cloud_client.RequestError(Malformed) => true
      _ => false
    }
    assert_true(failed)
  }
}

///|
test "approval mode saves only between turns and holds sending until saved" {
  let initial = deletion_state()
  assert_true(initial.can_choose_settings("a"))
  assert_eq(stored_approval(initial, "a"), "ask")
  // Choosing the mode already in effect saves nothing.
  assert_true(
    metadata_update(
      initial,
      Edit(account="fixture", session="a", edit=SetApproval("ask")),
    ) ==
    initial,
  )
  let running = {
    ..initial,
    sessions: initial.sessions.map(item => { ..item, generating: true, }),
  }
  assert_false(running.can_choose_settings("a"))
  assert_true(
    metadata_update(
      running,
      Edit(account="fixture", session="a", edit=SetApproval("review")),
    ) ==
    running,
  )
  let streaming = initial.replace("a", {
    ..initial.conversations["a"],
    generating: true,
  })
  assert_false(streaming.can_choose_settings("a"))
  let archived = {
    ..initial,
    sessions: initial.sessions.map(item => { ..item, archived: true, }),
  }
  assert_false(archived.can_edit("a", SetApproval("review")))
  let pending = metadata_update(
    initial,
    Edit(account="fixture", session="a", edit=SetApproval("review")),
  )
  assert_true(pending.metadata_saves["a"].edit is SetApproval("review"))
  assert_eq(stored_approval(pending, "a"), "ask")
  assert_false(pending.can_choose_settings("a"))
  // The next turn's engine starts with the mode the server holds.
  assert_false(pending.can_send("a"))
  let saved = metadata_update(
    pending,
    Edited(2, "a", pending.metadata_saves["a"].request),
  )
  assert_eq(stored_approval(saved, "a"), "review")
  assert_true(saved.metadata_saves.is_empty())
  assert_true(saved.can_send("a"))
  assert_true(saved.can_choose_settings("a"))
  let pending = metadata_update(
    saved,
    Edit(account="fixture", session="a", edit=SetApproval("ask")),
  )
  let refused = metadata_update(
    pending,
    EditFailed(2, "a", pending.metadata_saves["a"].request, Http(409)),
  )
  assert_eq(stored_approval(refused, "a"), "review")
  assert_true(refused.can_choose_settings("a"))
  assert_true(refused.can_send("a"))
  assert_true(refused.notice is Some(SettingsSaveRaced))
  // New Cloud drafts use automatic review before the server creates them.
  let drafting = metadata_update(initial, Create)
  guard drafting.creation is Some(creation) else { fail("expected a draft") }
  assert_true(drafting.can_choose_settings(creation.id))
  assert_eq(creation.approval, "review")
}

///|
/// The approval mode the catalog stores for `id`; its next turn starts with it.
fn stored_approval(state : State, id : String) -> String {
  state.sessions.iter().find_first(session => session.id == id).unwrap().approval
}

///|
test "a late repair never replaces another worktree in the same project" {
  let state = shared_checkout_state()
  let project = @workspace.ProjectId("project")
  let a : @interop.WorktreeRow = {
    name: "wt-1",
    present: false,
    path: None,
    sessions: ["a"],
  }
  let b = { ..a, name: "wt-2", sessions: ["b"], present: true, }
  let state = {
    ..state,
    sessions: [
      state.sessions[0],
      {
        ..state.sessions[1],
        location: Known(Worktree(project, @workspace.WorktreeId("wt-2"))),
      },
    ],
  }
  let read = metadata_update(state, Open("a"))
  let missing = read.checkout_reply(Ok([a, b]))
  let repair = metadata_update(missing, RepairWorktree("a"))
  let reading = metadata_update(repair, Open("b"))
  let newer = reading.checkout_reply(Ok([a, { ..b, present: false, }]))
  let restored = newer.checkout_reply(
    Ok([{ ..a, present: true, }, b]),
    request=repair.sequence,
  )
  assert_true(restored.can_launch("a"))
  assert_true(restored.checkout_missing("b"))
}

///|
test "a superseded project read cannot suppress a check after refusal" {
  let state = shared_checkout_state()
  let rows = state.worktrees[@workspace.ProjectId("project")].rows
  let earlier = metadata_update(state, Open("a"))
  let later = metadata_update(earlier, Open("b"))
  let ready = later.checkout_reply(Ok(rows))
  let (checking, _) = ready.load_checkout(
    "a",
    Some("token"),
    _ => @cmd.none,
    reason=Refused,
  )
  assert_true(checking.sequence > ready.sequence)
  assert_false(checking.can_launch("a"))
}
