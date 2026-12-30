///|
fn test_emit() -> @cmd.Emit[Msg] {
  @cmd.Emit(_ => @cmd.none)
}

///|
priv struct RecordedEvents {
  registered : Array[@protocol.SshProfile]
  removed : Array[String]
  ready : Array[String]
  unavailable : Array[(String, String, Bool)]
  connect_failed : Array[String]
  mismatched : Array[String]
  pick_requested : Array[String]
  mut pick_cancelled_count : Int32
}

///|
fn RecordedEvents::new() -> (RecordedEvents, (Event) -> @cmd.Cmd) {
  let rec : RecordedEvents = {
    registered: [],
    removed: [],
    ready: [],
    unavailable: [],
    connect_failed: [],
    mismatched: [],
    pick_requested: [],
    pick_cancelled_count: 0,
  }
  let on_event = (event : Event) => {
    match event {
      ModalOpenChanged(_) | Notification(..) => ()
      ProfileRegistered(profile) => rec.registered.push(profile)
      HostRemoved(id) => rec.removed.push(id)
      BridgeReady(id) => rec.ready.push(id)
      BridgeUnavailable(host~, message~, cancelled~) =>
        rec.unavailable.push((host, message, cancelled))
      ConnectFailed(id) => rec.connect_failed.push(id)
      HostMismatched(id) => rec.mismatched.push(id)
      PickProjectRequested(id) => rec.pick_requested.push(id)
      PickProjectCancelled => rec.pick_cancelled_count += 1
    }
    @cmd.none
  }
  (rec, on_event)
}

///|
fn test_env(
  locale~ : @i18n.Locale = English,
  focused~ : @interop.ChannelId = Local,
  online~ : Array[String] = [],
) -> Env {
  let online_hosts : Map[String, Bool] = Map([])
  for id in online {
    online_hosts[id] = true
  }
  { desktop: true, locale, focused, online_hosts, }
}

///|
fn sample_profile(id : String) -> @protocol.SshProfile {
  { id, command: "ssh build", projects: None, display_name: Some("Build"), }
}

///|
fn auth_event(id : String, attempt : Int32, request_id : Int32) -> Msg {
  BridgeEvent({
    host_id: id,
    attempt,
    epoch: attempt,
    event: {
      "authentication": {
        "request_id": request_id,
        "kind": "password",
        "prompt": "demo's password: ",
        "target": "demo",
        "retry": false,
      },
    },
  })
}

///|
fn ready_event(id : String, attempt : Int32, epoch~ : Int32 = attempt) -> Msg {
  BridgeEvent({
    host_id: id,
    attempt,
    epoch,
    event: {
      "method": "agent.connected",
      "params": { "protocol": @protocol.HostProtocolRevision },
    },
  })
}

///|
test "add modal keeps drafts, validation, and save retry state private inside ssh" {
  let emit = test_emit()
  let (rec, on_event) = RecordedEvents::new()
  let env = test_env()
  let (opened, _) = update_model(Model::initial(), env, OpenAdd, emit, on_event)
  assert_true(opened.modal == Some(Add))
  let (typed, _) = update_model(
    opened,
    env,
    CommandChanged("ssh"),
    emit,
    on_event,
  )
  let (typed, _) = update_model(
    typed,
    env,
    NameChanged(" My Host "),
    emit,
    on_event,
  )
  let (invalid, _) = update_model(typed, env, Save, emit, on_event)
  assert_false(invalid.busy)
  assert_true(invalid.modal_error is Some(_))
  let (edited, _) = update_model(
    invalid,
    env,
    CommandChanged("ssh dev@build"),
    emit,
    on_event,
  )
  assert_eq(edited.modal_error, None)
  let (pending, _) = update_model(edited, env, Save, emit, on_event)
  assert_true(pending.busy)
  // Stale op_gen is ignored.
  let (stale, _) = update_model(
    pending,
    env,
    SaveFinished(pending.op_gen - 1, false, Err("stale")),
    emit,
    on_event,
  )
  assert_true(stale.busy)
  assert_eq(stale.modal_error, None)
  // Current save error surfaces for retry.
  let (failed, _) = update_model(
    pending,
    env,
    SaveFinished(pending.op_gen, false, Err("save failed")),
    emit,
    on_event,
  )
  assert_false(failed.busy)
  assert_eq(failed.modal_error, Some("save failed"))
  // Retry succeeds, registers host, supersedes pending nav, and starts connect.
  let (retrying, _) = update_model(failed, env, Save, emit, on_event)
  let profile = sample_profile("added-host")
  let (saved, _) = update_model(
    retrying,
    env,
    SaveFinished(retrying.op_gen, false, Ok(profile)),
    emit,
    on_event,
  )
  assert_false(saved.busy)
  assert_eq(saved.adding_host, Some(profile.id))
  assert_true(saved.connecting.contains(profile.id))
  assert_eq(rec.registered.length(), 1)
  assert_eq(rec.pick_requested, [profile.id])
  // Readiness closes the Add Host modal and emits BridgeReady (Root owns opening picker).
  let (ready, _) = update_model(
    saved,
    env,
    ready_event(profile.id, 1, epoch=9),
    emit,
    on_event,
  )
  assert_false(ready.modal_open())
  assert_eq(ready.adding_host, None)
  assert_eq(rec.ready, [profile.id])
  @interop.set_ssh_epoch(Remote(profile.id), None)
  // Cancelling onboarding fences late readiness and emits PickProjectCancelled.
  let (cancelled, _) = update_model(saved, env, Close, emit, on_event)
  assert_eq(rec.pick_cancelled_count, 1)
  let (late, _) = update_model(
    cancelled,
    env,
    ready_event(profile.id, 1, epoch=9),
    emit,
    on_event,
  )
  assert_eq(late.adding_host, None)
  assert_eq(@interop.current_ssh_epoch(Remote(profile.id)), None)
}

///|
test "rename and remove flows handle cancellation, busy guards, failure retry, and late replies" {
  let emit = test_emit()
  let (rec, on_event) = RecordedEvents::new()
  let env = test_env()
  let profile = sample_profile("ssh-host")
  let other = sample_profile("ssh-other")
  let base = Model::initial().register_profile(profile).register_profile(other)
  let (details, _) = update_model(
    base,
    env,
    OpenDetails(profile.id),
    emit,
    on_event,
  )
  // Rename preserves ordering and returns to details.
  let (renaming, _) = update_model(details, env, StartRename, emit, on_event)
  assert_true(renaming.subview == Renaming(profile.id))
  let (edited, _) = update_model(
    renaming,
    env,
    NameChanged("Build server"),
    emit,
    on_event,
  )
  let (saving, _) = update_model(edited, env, Save, emit, on_event)
  let renamed = { ..profile, display_name: Some("Build server"), }
  let (renamed_state, _) = update_model(
    saving,
    env,
    SaveFinished(saving.op_gen, true, Ok(renamed)),
    emit,
    on_event,
  )
  assert_true(renamed_state.subview == Default)
  assert_true(renamed_state.hosts == [renamed, other])
  // Remove confirm intercepts Close without closing modal.
  let (confirming, _) = update_model(
    renamed_state,
    env,
    StartRemove(profile.id),
    emit,
    on_event,
  )
  let (cancelled, _) = update_model(confirming, env, Close, emit, on_event)
  assert_true(cancelled.subview == Default)
  assert_true(cancelled.modal == Some(Details(profile.id)))
  // Confirm removal blocks Close and duplicate ConfirmRemove while busy.
  let (removing, _) = update_model(
    confirming,
    env,
    ConfirmRemove(profile.id),
    emit,
    on_event,
  )
  assert_true(removing.busy)
  let (dup, _) = update_model(
    removing,
    env,
    ConfirmRemove(profile.id),
    emit,
    on_event,
  )
  assert_true(dup == removing)
  let (blocked, _) = update_model(removing, env, Close, emit, on_event)
  assert_true(blocked == removing)
  // Failure preserves host for retry.
  let (failed, _) = update_model(
    removing,
    env,
    RemoveFinished(removing.op_gen, profile.id, Err("disk unavailable")),
    emit,
    on_event,
  )
  assert_false(failed.busy)
  assert_eq(failed.modal_error, Some("disk unavailable"))
  assert_true(failed.hosts == [renamed, other])
  // Successful retry forgets host and ignores late Loaded/Connect.
  let (retrying, _) = update_model(
    failed,
    env,
    ConfirmRemove(profile.id),
    emit,
    on_event,
  )
  let (removed, _) = update_model(
    retrying,
    env,
    RemoveFinished(retrying.op_gen, profile.id, Ok(())),
    emit,
    on_event,
  )
  assert_true(removed.hosts == [other])
  assert_false(removed.modal_open())
  assert_eq(rec.removed, [profile.id])
  let (late, _) = update_model(
    removed,
    env,
    Loaded(Ok({ hosts: [profile, other], })),
    emit,
    on_event,
  )
  let (late, _) = update_model(late, env, Connect(profile.id), emit, on_event)
  assert_true(late.hosts == [other])
  assert_false(late.connecting.contains(profile.id))
}

///|
test "authentication deduplicates submits and events, scopes reveal, and fences cancelled attempts" {
  let emit = test_emit()
  let (rec, on_event) = RecordedEvents::new()
  let env = test_env()
  let front = sample_profile("front")
  let back = sample_profile("back")
  let base = Model::initial().register_profile(front).register_profile(back)
  let (m, _) = update_model(base, env, OpenDetails("front"), emit, on_event)
  let (m, _) = update_model(m, env, Connect("front"), emit, on_event)
  let (dup, _) = update_model(m, env, Connect("front"), emit, on_event)
  assert_eq(dup.next_attempt, 1)
  let (m, _) = update_model(dup, env, auth_event("front", 1, 1), emit, on_event)
  let (m, _) = update_model(m, env, ToggleReveal, emit, on_event)
  assert_eq(m.revealed_for, Some(("front", 1)))
  // Background challenge preserves front modal and reveal.
  let (m, _) = update_model(m, env, Connect("back"), emit, on_event)
  let (m, _) = update_model(m, env, auth_event("back", 2, 1), emit, on_event)
  assert_eq(m.details_host(), Some("front"))
  assert_eq(m.revealed_for, Some(("front", 1)))
  assert_eq(m.authentication.length(), 2)
  assert_true(m.intents.get("back") is Some(Background))
  // Switching details to back resets reveal.
  let (selected_back, _) = update_model(
    m,
    env,
    OpenDetails("back"),
    emit,
    on_event,
  )
  assert_eq(selected_back.revealed_for, None)
  // SubmitAuth deduplicates and clears reveal.
  let (submitted, _) = update_model(m, env, SubmitAuth, emit, on_event)
  assert_eq(submitted.revealed_for, None)
  assert_true(
    submitted.authentication.get("front") is Some({ submitting: true, .. }),
  )
  let (dup_submit, _) = update_model(submitted, env, SubmitAuth, emit, on_event)
  assert_true(dup_submit == submitted)
  let (consumed, _) = update_model(
    submitted,
    env,
    BridgeEvent({
      host_id: "front",
      attempt: 1,
      epoch: 1,
      event: { "authentication_submitted": 1 },
    }),
    emit,
    on_event,
  )
  let (late_req, _) = update_model(
    consumed,
    env,
    auth_event("front", 1, 1),
    emit,
    on_event,
  )
  assert_false(late_req.authentication.contains("front"))
  // Cancelling DetailsConnect keeps Details open and emits cancelled=true disconnect.
  let (next_req, _) = update_model(
    late_req,
    env,
    auth_event("front", 1, 2),
    emit,
    on_event,
  )
  let (cancelled, _) = update_model(next_req, env, Close, emit, on_event)
  assert_eq(cancelled.details_host(), Some("front"))
  assert_false(cancelled.authentication.contains("front"))
  assert_true(
    rec.unavailable.last() == Some(("front", "SSH disconnected", true)),
  )
  let (retry, _) = update_model(
    cancelled,
    env,
    Connect("front"),
    emit,
    on_event,
  )
  assert_eq(retry.next_attempt, 3)
  let (stale, _) = update_model(
    retry,
    env,
    Failed("front", 1, "old command"),
    emit,
    on_event,
  )
  assert_true(stale == retry)
}

///|
test "foreground intents and existing-host SelectHost restore modal or picker on cancel and failure" {
  let emit = test_emit()
  for workspace in [false, true] {
    let (rec, on_event) = RecordedEvents::new()
    let id = "intent-host"
    let base = Model::initial().register_profile(sample_profile(id))
    let env = test_env(focused=if workspace { Remote(id) } else { Local })
    let start = if workspace {
      base
    } else {
      update_model(base, env, OpenDetails(id), emit, on_event).0
    }
    let (connecting, _) = update_model(start, env, Connect(id), emit, on_event)
    let (waiting, _) = update_model(
      connecting,
      env,
      auth_event(id, 1, 1),
      emit,
      on_event,
    )
    assert_eq(waiting.details_host(), Some(id))
    let (cancelled, _) = update_model(waiting, env, Close, emit, on_event)
    assert_eq(cancelled.details_host(), if workspace { None } else { Some(id) })
    let (ready, _) = update_model(
      waiting,
      env,
      ready_event(id, 1),
      emit,
      on_event,
    )
    assert_eq(ready.details_host(), if workspace { None } else { Some(id) })
    assert_eq(rec.ready, [id])
    @interop.set_ssh_epoch(Remote(id), None)
  }
  // Existing-host SelectHost from Details restores Details and suspended picker on failure.
  let (rec, on_event) = RecordedEvents::new()
  let id = "existing-select"
  let env = test_env()
  let base = Model::initial().register_profile(sample_profile(id))
  let (details, _) = update_model(base, env, OpenDetails(id), emit, on_event)
  let (connecting, _) = update_model(
    details,
    env,
    SelectHost(id),
    emit,
    on_event,
  )
  assert_eq(rec.pick_requested, [id])
  let (failed, _) = update_model(
    connecting,
    env,
    BridgeEvent({
      host_id: id,
      attempt: 1,
      epoch: 1,
      event: { "disconnected": "authentication exhausted" },
    }),
    emit,
    on_event,
  )
  assert_eq(failed.details_host(), Some(id))
  assert_eq(failed.adding_host, None)
  assert_eq(rec.pick_cancelled_count, 1)
  assert_eq(failed.host_errors.get(id), Some("authentication exhausted"))
}

///|
test "protocol mismatch retires attempt with localized error and unexpected disconnect retries once" {
  let emit = test_emit()
  let (rec, on_event) = RecordedEvents::new()
  let id = "ssh-proto"
  let base = Model::initial().register_profile(sample_profile(id))
  let zh_env = test_env(locale=SimplifiedChinese, focused=Remote(id))
  let (connecting, _) = update_model(base, zh_env, Connect(id), emit, on_event)
  let (rejected, _) = update_model(
    connecting,
    zh_env,
    BridgeEvent({
      host_id: id,
      attempt: 1,
      epoch: 7,
      event: {
        "method": "agent.connected",
        "params": { "protocol": @protocol.HostProtocolRevision + 1 },
      },
    }),
    emit,
    on_event,
  )
  assert_eq(rec.mismatched, [id])
  assert_false(rejected.attempts.contains(id))
  let err = rejected.host_errors.get(id).unwrap()
  assert_true(err.contains("协议不兼容"))
  assert_true(err.contains("请更新本机 MoonBit 365"))
  // Unexpected disconnect from online host retries once, then stops on failure.
  let (retry, _) = update_model(
    rejected,
    test_env(),
    Connect(id),
    emit,
    on_event,
  )
  let (ready, _) = update_model(
    retry,
    test_env(),
    ready_event(id, 2, epoch=8),
    emit,
    on_event,
  )
  let online_env = test_env(online=[id])
  let (retrying, _) = update_model(
    ready,
    online_env,
    BridgeEvent({
      host_id: id,
      attempt: 2,
      epoch: 8,
      event: { "disconnected": "network lost" },
    }),
    emit,
    on_event,
  )
  assert_eq(retrying.next_attempt, 3)
  assert_true(retrying.connecting.contains(id))
  let (stopped, _) = update_model(
    retrying,
    test_env(),
    BridgeEvent({
      host_id: id,
      attempt: 3,
      epoch: 3,
      event: { "disconnected": "host unavailable" },
    }),
    emit,
    on_event,
  )
  assert_false(stopped.connecting.contains(id))
  assert_eq(stopped.host_errors.get(id), Some("host unavailable"))
  assert_eq(stopped.next_attempt, 3)
  // Failed connect emits ConnectFailed so navigation deactivates connect_active.
  let (again, _) = update_model(
    stopped,
    test_env(),
    Connect(id),
    emit,
    on_event,
  )
  let (_, rpc_failed) = update_model(
    again,
    test_env(),
    Failed(id, 4, "connection refused"),
    emit,
    on_event,
  )
  ignore(rpc_failed)
  assert_eq(rec.connect_failed, [id])
  @interop.set_ssh_epoch(Remote(id), None)
}

///|
test "reactive projections cut off unrelated modal typing and background host updates" {
  let emit = test_emit()
  let (_, on_event) = RecordedEvents::new()
  let env = test_env()
  let alpha = sample_profile("alpha")
  let beta = sample_profile("beta")
  let base = Model::initial().register_profile(alpha).register_profile(beta)
  let (opened, _) = update_model(base, env, OpenAdd, emit, on_event)
  let (typed, _) = update_model(
    opened,
    env,
    CommandChanged("ssh user@alpha"),
    emit,
    on_event,
  )
  let (typed, _) = update_model(
    typed,
    env,
    NameChanged("Alpha Box"),
    emit,
    on_event,
  )
  let online : Map[String, Bool] = Map([])
  // Typing in modal does not alter modal projection for closed hosts or
  // settings / context / onboarding projections.
  let before_settings : SettingsProjection = {
    rows: opened.hosts.map(host => {
      host,
      online: online.get(host.id).unwrap_or(false),
      phase: opened.connecting.get(host.id),
      error: opened.host_errors.get(host.id),
      needs_auth: opened.authentication.contains(host.id),
    }),
    load_error: opened.load_error,
  }
  let after_settings : SettingsProjection = {
    rows: typed.hosts.map(host => {
      host,
      online: online.get(host.id).unwrap_or(false),
      phase: typed.connecting.get(host.id),
      error: typed.host_errors.get(host.id),
      needs_auth: typed.authentication.contains(host.id),
    }),
    load_error: typed.load_error,
  }
  assert_true(before_settings == after_settings)
  // Background host connection does not alter alpha's open Details modal projection.
  let (alpha_details, _) = update_model(
    base,
    env,
    OpenDetails("alpha"),
    emit,
    on_event,
  )
  let before_modal = project_modal(alpha_details, online)
  let (beta_connecting, _) = update_model(
    alpha_details,
    env,
    Connect("beta"),
    emit,
    on_event,
  )
  let after_modal = project_modal(beta_connecting, online)
  assert_true(before_modal == after_modal)
}

///|
test "WorkspaceConnect callbacks for host A preserve host B Add Host draft and in-flight save" {
  let emit = test_emit()
  let host_a = sample_profile("host-a")
  let base = Model::initial().register_profile(host_a)
  let env_a = test_env(focused=Remote("host-a"))
  let (_, on_event) = RecordedEvents::new()
  // Start WorkspaceConnect on host A, then open Add Host and type host B.
  let (connecting_a, _) = update_model(
    base,
    env_a,
    Connect("host-a"),
    emit,
    on_event,
  )
  assert_true(connecting_a.intents.get("host-a") is Some(WorkspaceConnect))
  let (adding_b, _) = update_model(connecting_a, env_a, OpenAdd, emit, on_event)
  let (adding_b, _) = update_model(
    adding_b,
    env_a,
    CommandChanged("ssh dev@host-b"),
    emit,
    on_event,
  )
  let (adding_b, _) = update_model(
    adding_b,
    env_a,
    NameChanged("Host B"),
    emit,
    on_event,
  )
  let (saving_b, _) = update_model(adding_b, env_a, Save, emit, on_event)
  let b_op_gen = saving_b.op_gen
  let host_b = sample_profile("host-b")
  // 1. Host A becomes ready while host B is being saved: B's modal, draft, and op_gen stay intact.
  let (after_ready, _) = update_model(
    saving_b,
    env_a,
    ready_event("host-a", 1, epoch=11),
    emit,
    on_event,
  )
  assert_true(after_ready.modal == Some(Add))
  assert_eq(after_ready.command, "ssh dev@host-b")
  assert_eq(after_ready.display_name, "Host B")
  assert_true(after_ready.busy)
  assert_eq(after_ready.op_gen, b_op_gen)
  let (saved_b, _) = update_model(
    after_ready,
    env_a,
    SaveFinished(b_op_gen, false, Ok(host_b)),
    emit,
    on_event,
  )
  assert_true(saved_b.has_host("host-b"))
  @interop.set_ssh_epoch(Remote("host-a"), None)
  // 2. Host A disconnects while host B Add Host is open: B's draft and save remain intact.
  let (after_disconnect, _) = update_model(
    saving_b,
    env_a,
    BridgeEvent({
      host_id: "host-a",
      attempt: 1,
      epoch: 1,
      event: { "disconnected": "connection refused" },
    }),
    emit,
    on_event,
  )
  assert_true(after_disconnect.modal == Some(Add))
  assert_eq(after_disconnect.command, "ssh dev@host-b")
  assert_eq(after_disconnect.display_name, "Host B")
  assert_eq(after_disconnect.op_gen, b_op_gen)
  // 3. Explicit Disconnect(host-a) while host B Add Host is open does not wipe B.
  let (after_cancel_a, _) = update_model(
    saving_b,
    env_a,
    Disconnect("host-a"),
    emit,
    on_event,
  )
  assert_true(after_cancel_a.modal == Some(Add))
  assert_eq(after_cancel_a.command, "ssh dev@host-b")
  assert_eq(after_cancel_a.op_gen, b_op_gen)
  // 4. Connect RPC failure for host A preserves host B's busy save lock and SaveFinished.
  let (after_rpc_fail_a, _) = update_model(
    saving_b,
    env_a,
    Failed("host-a", 1, "rpc failed"),
    emit,
    on_event,
  )
  assert_true(after_rpc_fail_a.busy)
  assert_true(after_rpc_fail_a.modal == Some(Add))
  assert_eq(after_rpc_fail_a.op_gen, b_op_gen)
  let (saved_b_after_fail, _) = update_model(
    after_rpc_fail_a,
    env_a,
    SaveFinished(b_op_gen, false, Ok(host_b)),
    emit,
    on_event,
  )
  assert_true(saved_b_after_fail.has_host("host-b"))
  assert_false(saved_b_after_fail.busy)
}

///|
test "AuthFailed reports non-cancelled BridgeUnavailable with the failure message" {
  let emit = test_emit()
  let (rec, on_event) = RecordedEvents::new()
  let id = "auth-fail-host"
  let base = Model::initial().register_profile(sample_profile(id))
  let env = test_env(focused=Remote(id))
  let (connecting, _) = update_model(base, env, Connect(id), emit, on_event)
  let (waiting_auth, _) = update_model(
    connecting,
    env,
    auth_event(id, 1, 1),
    emit,
    on_event,
  )
  assert_true(waiting_auth.modal == Some(Details(id)))
  // AuthFailed emits cancelled=false with the error message (preserving navigation target).
  let (submitted, _) = update_model(
    waiting_auth,
    env,
    SubmitAuth,
    emit,
    on_event,
  )
  let (auth_failed, _) = update_model(
    submitted,
    env,
    AuthFailed(id, 1, 1, "auth RPC failed"),
    emit,
    on_event,
  )
  assert_eq(auth_failed.host_errors.get(id), Some("auth RPC failed"))
  assert_true(rec.unavailable.last() == Some((id, "auth RPC failed", false)))
}

///|
test "protocol mismatch during Add Host onboarding keeps adding_host identity and surfaces error" {
  let emit = test_emit()
  let (rec, on_event) = RecordedEvents::new()
  let zh_env = test_env(locale=SimplifiedChinese)
  let (opened, _) = update_model(
    Model::initial(),
    zh_env,
    OpenAdd,
    emit,
    on_event,
  )
  let (typed, _) = update_model(
    opened,
    zh_env,
    CommandChanged("ssh dev@proto-host"),
    emit,
    on_event,
  )
  let (saving, _) = update_model(typed, zh_env, Save, emit, on_event)
  let profile = sample_profile("proto-add")
  let (connecting, _) = update_model(
    saving,
    zh_env,
    SaveFinished(saving.op_gen, false, Ok(profile)),
    emit,
    on_event,
  )
  assert_eq(connecting.adding_host, Some("proto-add"))
  let (rejected, _) = update_model(
    connecting,
    zh_env,
    BridgeEvent({
      host_id: "proto-add",
      attempt: 1,
      epoch: 1,
      event: {
        "method": "agent.connected",
        "params": { "protocol": @protocol.HostProtocolRevision + 1 },
      },
    }),
    emit,
    on_event,
  )
  assert_eq(rec.mismatched, ["proto-add"])
  // Host identity stays pinned in Add modal (preventing duplicate submit) and shows upgrade message.
  assert_eq(rejected.adding_host, Some("proto-add"))
  let projected = project_modal(rejected, Map([])).unwrap()
  assert_eq(projected.adding_host, Some("proto-add"))
  let visible_err = projected.visible_error.unwrap()
  assert_true(visible_err.contains("协议不兼容"))
  assert_true(visible_err.contains("请更新本机 MoonBit 365"))
  // Protocol mismatch is not a user cancel, so Root retains PickProject for retry.
  assert_true(rec.unavailable.last() is Some(("proto-add", _, false)))
}

///|
test "failed AddProject clears attempt intent so later WorkspaceConnect auto-opens auth and isolates host B" {
  let emit = test_emit()
  let (rec, on_event) = RecordedEvents::new()
  let host_a = sample_profile("host-a-stale")
  let host_b = sample_profile("host-b-stale")
  let base = Model::initial().register_profile(host_a).register_profile(host_b)
  // 1. Add Project for host A fails (return_to_entry clears modal and attempt intent).
  let (picking_a, _) = update_model(
    base,
    test_env(),
    SelectHost("host-a-stale"),
    emit,
    on_event,
  )
  assert_true(picking_a.intents.get("host-a-stale") is Some(AddProject))
  let (failed_a, _) = update_model(
    picking_a,
    test_env(),
    BridgeEvent({
      host_id: "host-a-stale",
      attempt: 1,
      epoch: 1,
      event: { "disconnected": "connection refused" },
    }),
    emit,
    on_event,
  )
  assert_false(failed_a.intents.contains("host-a-stale"))
  assert_false(failed_a.modal_open())
  let cancels_after_a = rec.pick_cancelled_count
  // 2. Later opening a cached project on A starts WorkspaceConnect (not stale AddProject),
  // so an authentication prompt automatically opens Details(A).
  let env_a = test_env(focused=Remote("host-a-stale"))
  let (reconnecting_a, _) = update_model(
    failed_a,
    env_a,
    Connect("host-a-stale"),
    emit,
    on_event,
  )
  assert_true(
    reconnecting_a.intents.get("host-a-stale") is Some(WorkspaceConnect),
  )
  let (auth_opened, _) = update_model(
    reconnecting_a,
    env_a,
    auth_event("host-a-stale", 2, 1),
    emit,
    on_event,
  )
  assert_eq(auth_opened.details_host(), Some("host-a-stale"))
  // 3. While A is reconnecting, user starts Add Project for B; A failing again must NOT
  // close B's modal or emit PickProjectCancelled.
  let (picking_b, _) = update_model(
    reconnecting_a,
    env_a,
    SelectHost("host-b-stale"),
    emit,
    on_event,
  )
  assert_eq(picking_b.details_host(), Some("host-b-stale"))
  let (after_a_fail, _) = update_model(
    picking_b,
    env_a,
    BridgeEvent({
      host_id: "host-a-stale",
      attempt: 2,
      epoch: 2,
      event: { "disconnected": "network down" },
    }),
    emit,
    on_event,
  )
  assert_eq(after_a_fail.details_host(), Some("host-b-stale"))
  assert_eq(rec.pick_cancelled_count, cancels_after_a)
}

///|
test "retrying existing-host SelectHost after AuthFailed closes Details on readiness" {
  let emit = test_emit()
  let (rec, on_event) = RecordedEvents::new()
  let id = "auth-retry-pick"
  let env = test_env()
  let base = Model::initial().register_profile(sample_profile(id))
  let (connecting, _) = update_model(base, env, SelectHost(id), emit, on_event)
  assert_eq(connecting.details_host(), Some(id))
  assert_true(connecting.modal_for_pick)
  let (waiting_auth, _) = update_model(
    connecting,
    env,
    auth_event(id, 1, 1),
    emit,
    on_event,
  )
  let (submitted, _) = update_model(
    waiting_auth,
    env,
    SubmitAuth,
    emit,
    on_event,
  )
  let (auth_failed, _) = update_model(
    submitted,
    env,
    AuthFailed(id, 1, 1, "auth submit failed"),
    emit,
    on_event,
  )
  assert_eq(auth_failed.details_host(), Some(id))
  assert_true(auth_failed.modal_for_pick)
  assert_false(auth_failed.intents.contains(id))
  // Clicking Retry inside Details starts a fresh AddProject attempt, and readiness closes Details.
  let (retrying, _) = update_model(
    auth_failed,
    env,
    Connect(id),
    emit,
    on_event,
  )
  assert_true(retrying.intents.get(id) is Some(AddProject))
  let (ready, _) = update_model(
    retrying,
    env,
    ready_event(id, 2, epoch=2),
    emit,
    on_event,
  )
  assert_false(ready.modal_open())
  assert_eq(rec.ready, [id])
  @interop.set_ssh_epoch(Remote(id), None)
}
