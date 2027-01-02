///|
test "terminal control results do not consume or restore the user's editable draft" {
  let state = controls_fixture()
  let owner = @interop.Cloud(account=state.user_id.unwrap(), session="session")
  let user_draft : @composer.Draft = {
    task: "Editable draft",
    mentions: [],
    images: [],
  }
  let user_attachment = @protocol.AttachmentBytes(
    name="note.txt",
    data_base64="AA==",
  )
  let before = {
    ..state.conversations["session"],
    initial_submission: Some(user_draft),
    initial_attachments: [user_attachment],
  }
  let state = state.replace("session", before)
  let action = @composer.FollowupSubmitted(
    identity={ owner, archive_generation: 0, },
    draft={ task: "output", mentions: [], images: [], },
    choice=@composer.SteerNow,
    attachments=[],
  )
  let (pending, _, _) = update(
    state,
    ControlAction(owner, action),
    @cmd.Emit(_ => @cmd.none),
    token="token",
    navigation=0,
  )
  let (pending_conv, found) = pending.conversations["session"].with_preserved_draft(
    before,
    result_id="command",
  )
  assert_true(found)
  let input = pending_conv.control_inputs[0]
  let pending_state = pending.replace("session", pending_conv)
  let (accepted_state, _, _) = update(
    pending_state,
    ControlFinished(pending_state.epoch, "session", "task", input.key, Accepted),
    @cmd.Emit(_ => @cmd.none),
    token="token",
    navigation=0,
  )
  let accepted = accepted_state.conversations["session"]
  assert_eq(accepted.submission_sequence, before.submission_sequence)
  assert_eq(accepted.initial_submission, Some(user_draft))
  assert_eq(accepted.initial_attachments, [user_attachment])
  let (rejected_state, _, _) = update(
    accepted_state,
    ControlFinished(
      accepted_state.epoch,
      "session",
      "task",
      input.key,
      Rejected("rejected"),
    ),
    @cmd.Emit(_ => @cmd.none),
    token="token",
    navigation=0,
  )
  let rejected = rejected_state.conversations["session"]
  assert_eq(rejected.initial_submission, Some(user_draft))
  assert_eq(rejected.initial_attachments, [user_attachment])
}

///|
test "Cloud submits InteractiveAnswer mentions and preserves drafts across preparation, acceptance, and 304 failure recovery" {
  let base = controls_fixture()
  let owner = @interop.Cloud(account=base.user_id.unwrap(), session="session")
  let user_draft : @composer.Draft = {
    task: "Unsent user draft",
    mentions: [],
    images: [],
  }
  let user_attachment = @protocol.AttachmentBytes(
    name="draft.pdf",
    data_base64="AA==",
  )
  let idle_conv = {
    ..base.conversations["session"],
    generating: false,
    sending: false,
    control: Some({
      ..base.conversations["session"].control.unwrap(),
      active_task_id: None,
      status: Idle,
    }),
    initial_submission: Some(user_draft),
    initial_attachments: [user_attachment],
  }
  let idle = base.replace("session", idle_conv)
  let snapshot = @mention_context.artifact_snapshot(
    "scratch/artifact/speedup-v1.html", "{\"title\":\"Parallel speedup · 50% sequential\",\"state\":{\"serial_percent\":50,\"workers\":8}}",
  ).unwrap()
  let followup_draft : @composer.Draft = {
    task: "Why is it 1.78x?",
    mentions: [
      { ref_: @mention_context.InteractiveAnswer(snapshot), range: None, },
    ],
    images: [],
  }
  let (submitted, _, _) = update(
    idle,
    SubmitAttachments(owner, followup_draft, [user_attachment]),
    @cmd.Emit(_ => @cmd.none),
    token="token",
    navigation=0,
  )
  let after_submit = submitted.conversations["session"]
  assert_true(
    after_submit.pending is Some({ content, .. }) &&
    content.text().contains("<interactive_answer>") &&
    content.text().contains("Why is it 1.78x?"),
  )
  let (preserved, found) = after_submit.with_preserved_draft(idle_conv)
  assert_true(found)
  assert_true(
    preserved.pending is Some({ result_id: None, preserve_draft: true, .. }),
  )
  assert_false(preserved.should_detach_pending_submission())
  assert_eq(preserved.initial_submission, Some(user_draft))
  assert_eq(preserved.initial_attachments, [user_attachment])
  let preserved_state = submitted.replace("session", preserved)

  let prepared = { ..followup_draft, task: "Prepared", }
  let prepared_content = prompt_content(prepared)
  let (prepared_state, _, _) = update(
    preserved_state,
    InputPrepared(
      preserved_state.epoch,
      "session",
      Turn(preserved.send_request),
      Ok(prompt_content(prepared)),
    ),
    @cmd.Emit(_ => @cmd.none),
    token="token",
    navigation=0,
  )
  let after_prepare = prepared_state.conversations["session"]
  assert_true(
    after_prepare.pending is Some({ content, preserve_draft: true, .. }) &&
    content == prepared_content,
  )
  assert_eq(after_prepare.initial_submission, Some(user_draft))
  assert_eq(after_prepare.initial_attachments, [user_attachment])

  // Real SendAccepted + task_started admission leaves submission_sequence and user draft untouched.
  let (accepted_state, _, _) = update(
    prepared_state,
    SendAccepted(prepared_state.epoch, "session", after_prepare.send_request),
    @cmd.Emit(_ => @cmd.none),
    token="token",
    navigation=0,
  )
  let (admitted_state, _, _) = update(
    accepted_state,
    StreamEvent(accepted_state.epoch, "session", after_prepare.request, {
      session_id: "session",
      task_id: "task-new",
      seq: 3,
      kind: "task_started",
      data: {},
    }),
    @cmd.Emit(_ => @cmd.none),
    token="token",
    navigation=0,
  )
  let admitted = admitted_state.conversations["session"]
  assert_true(admitted.pending is None)
  assert_eq(admitted.submission_sequence, idle_conv.submission_sequence)
  assert_eq(admitted.initial_submission, Some(user_draft))
  assert_eq(admitted.initial_attachments, [user_attachment])

  // Real SendFailed(Http(500)) followed by 304 HistoryUnchanged clears the failed
  // pending submission, keeps the user's draft intact, and allows re-sending the
  // identical follow-up with preserve_draft set.
  let (failed_state, _, _) = update(
    prepared_state,
    SendFailed(
      prepared_state.epoch,
      "session",
      after_prepare.send_request,
      Http(500),
    ),
    @cmd.Emit(_ => @cmd.none),
    token="token",
    navigation=0,
  )
  let after_fail = failed_state.conversations["session"]
  assert_false(after_fail.sending)
  assert_true(after_fail.notice == Some(Notice::Failure(Http(500))))
  assert_true(after_fail.pending is Some(_))
  let (unchanged_state, _, _) = update(
    failed_state,
    HistoryUnchanged(
      failed_state.epoch,
      "session",
      after_fail.request,
      "etag-unchanged",
    ),
    @cmd.Emit(_ => @cmd.none),
    token="token",
    navigation=0,
  )
  let after_304 = unchanged_state.conversations["session"]
  assert_true(after_304.pending is None)
  assert_false(after_304.history_required)
  assert_eq(after_304.initial_submission, Some(user_draft))
  assert_eq(after_304.initial_attachments, [user_attachment])
  let (resent, _, _) = update(
    unchanged_state,
    Submit(owner, followup_draft),
    @cmd.Emit(_ => @cmd.none),
    token="token",
    navigation=0,
  )
  let (resent_preserved, resent_found) = resent.conversations["session"].with_preserved_draft(
    after_304,
  )
  assert_true(resent_found)
  assert_true(
    resent_preserved.pending
    is Some({ result_id: None, preserve_draft: true, .. }),
  )
  assert_eq(resent_preserved.initial_submission, Some(user_draft))
  assert_eq(resent_preserved.initial_attachments, [user_attachment])

  // Deferred client-tools outgoing prompt propagates preserve_draft, result_id,
  // and attachments through ClientToolsReady into pending.
  let waiting_conv = { ..idle_conv, client_tools_ready: false, }
  let deferred_state = { ..idle, client_tools: true, }.replace(
    "session", waiting_conv,
  )
  let (deferred, _, _) = update(
    deferred_state,
    Submit(owner, followup_draft),
    @cmd.Emit(_ => @cmd.none),
    token="token",
    navigation=0,
    client_tools=true,
  )
  let (deferred_conv, deferred_found) = deferred.conversations["session"].with_preserved_draft(
    waiting_conv,
    result_id="shell-out",
  )
  assert_true(deferred_found)
  assert_true(
    deferred_conv.outgoing
    is Some(
      {
        input: Prompt(preserve_draft=true, result_id=Some("shell-out"), ..),
        ..
      },
    ),
  )
  assert_false(deferred_conv.should_detach_pending_submission())
  assert_eq(deferred_conv.initial_attachments, [user_attachment])
  let (sent_after_ready, _) = deferred
    .replace("session", { ..deferred_conv, client_tools_ready: true, })
    .send_pending("session", Some("token"), @cmd.Emit(_ => @cmd.none))
  assert_true(
    sent_after_ready.conversations["session"].pending
    is Some({ result_id: Some("shell-out"), preserve_draft: true, .. }),
  )
}

///|
test "Cloud steer and queue previews render InteractiveAnswer chips and preserve draft, attachments, and queue_edit" {
  let state = controls_fixture()
  let owner = @interop.Cloud(account=state.user_id.unwrap(), session="session")
  let user_draft : @composer.Draft = {
    task: "Keep typing",
    mentions: [],
    images: [],
  }
  let user_attachment = @protocol.AttachmentBytes(
    name="keep.txt",
    data_base64="AA==",
  )
  let existing_queue_item : QueueEntry = {
    id: "q-existing",
    content: @wire.Content([Text("Existing queued item")]),
  }
  let before = {
    ..state.conversations["session"],
    initial_submission: Some(user_draft),
    initial_attachments: [user_attachment],
    queue_edit: Some("q-existing"),
    control: Some({
      ..state.conversations["session"].control.unwrap(),
      queue: [existing_queue_item],
    }),
  }
  // Active queue_edit switches primary_action to SaveQueue; without queue_edit
  // both Steer and Queue report steer_available=true and queue_available=true.
  assert_true(
    before.control_primary_action(@composer.Queue, ready=true)
    is @composer.Running(submit=SaveQueue, ..),
  )
  let without_edit = { ..before, queue_edit: None, }
  assert_true(
    without_edit.control_primary_action(@composer.Steer, ready=true)
    is @composer.Running(
      steer_available=true,
      queue_available=true,
      submit=Steer,
      ..
    ),
  )
  assert_true(
    without_edit.control_primary_action(@composer.Queue, ready=true)
    is @composer.Running(
      steer_available=true,
      queue_available=true,
      submit=Queue,
      ..
    ),
  )
  let state = state.replace("session", before)
  let snapshot = @mention_context.artifact_snapshot(
    "scratch/artifact/speedup-v1.html", "{\"title\":\"Parallel speedup · 50% sequential\",\"state\":{\"serial_percent\":50}}",
  ).unwrap()
  let followup : @composer.Draft = {
    task: "Explain this point",
    mentions: [
      { ref_: @mention_context.InteractiveAnswer(snapshot), range: None, },
    ],
    images: [],
  }

  // 1. SteerNow follow-up collapses preview chip and preserves draft/attachments/queue_edit
  //    through ControlFinished(Accepted) and a live SteerDropped event.
  let steer_action = @composer.FollowupSubmitted(
    identity={ owner, archive_generation: 0, },
    draft=followup,
    choice=@composer.SteerNow,
    attachments=[],
  )
  let (steered, _, _) = update(
    state,
    ControlAction(owner, steer_action),
    @cmd.Emit(_ => @cmd.none),
    token="token",
    navigation=0,
  )
  let (steered_conv, found) = steered.conversations["session"].with_preserved_draft(
    before,
  )
  assert_true(found)
  assert_true(
    steered_conv.control_inputs[0]
    is { result_id: None, preserve_draft: true, .. },
  )
  assert_false(steered_conv.should_detach_pending_submission())
  assert_eq(steered_conv.queue_edit, Some("q-existing"))
  assert_eq(steered_conv.initial_submission, Some(user_draft))
  assert_eq(steered_conv.initial_attachments, [user_attachment])
  assert_true(
    steered_conv.control_context(ready=true)
    is [
      @composer.PendingSteerPanel(items=[{ content, .. }]),
      @composer.QueuedInputPanel(..),
    ] &&
    content.contains("Explain this point") &&
    content.contains("◈Parallel speedup · 50% sequential") &&
    !content.contains("<interactive_answer>"),
  )
  let key = steered_conv.control_inputs[0].key
  let steered_state = steered.replace("session", steered_conv)
  let (acked_state, _, _) = update(
    steered_state,
    ControlFinished(steered_state.epoch, "session", "task", key, Accepted),
    @cmd.Emit(_ => @cmd.none),
    token="token",
    navigation=0,
  )
  let acked = acked_state.conversations["session"]
  assert_eq(acked.submission_sequence, before.submission_sequence)
  assert_eq(acked.initial_submission, Some(user_draft))
  assert_eq(acked.initial_attachments, [user_attachment])
  assert_eq(acked.queue_edit, Some("q-existing"))
  let stream = acked.stream.unwrap()
  let (dropped_state, _, _) = update(
    acked_state,
    WatchEvent(
      acked_state.epoch,
      "session",
      stream,
      NativeEvent({
        session_id: "session",
        task_id: Some("task"),
        seq: 3,
        data: @wire.SteerDropped(
          content=@wire.Content([Text(followup.prompt())]),
          submission_id=Some(key),
        ).to_json(),
      }),
    ),
    @cmd.Emit(_ => @cmd.none),
    token="token",
    navigation=0,
  )
  let dropped = dropped_state.conversations["session"]
  assert_true(dropped.control_inputs.is_empty())
  assert_eq(dropped.initial_submission, Some(user_draft))
  assert_eq(dropped.initial_attachments, [user_attachment])
  assert_eq(dropped.queue_edit, Some("q-existing"))
  assert_true(dropped.notice == Some(AdditionalInputNotApplied))

  // 2. QueueNext follow-up collapses preview chip while Queueing and in snapshot,
  //    and preserves draft/attachments/queue_edit across acceptance and rejection.
  let queue_action = @composer.FollowupSubmitted(
    identity={ owner, archive_generation: 0, },
    draft=followup,
    choice=@composer.QueueNext,
    attachments=[],
  )
  let (queued, _, _) = update(
    state,
    ControlAction(owner, queue_action),
    @cmd.Emit(_ => @cmd.none),
    token="token",
    navigation=0,
  )
  let (queued_conv, queued_found) = queued.conversations["session"].with_preserved_draft(
    before,
  )
  assert_true(queued_found)
  assert_true(
    queued_conv.control_inputs[0]
    is { operation: QueueAdd(..), preserve_draft: true, result_id: None, .. },
  )
  assert_false(queued_conv.should_detach_pending_submission())
  assert_true(
    queued_conv.control_context(ready=true)
    is [
      @composer.QueuedInputPanel(
        items=[_, { content, state: Queueing, .. }],
        ..
      ),
    ] &&
    content.contains("Explain this point") &&
    content.contains("◈Parallel speedup · 50% sequential") &&
    !content.contains("<interactive_answer>"),
  )
  let q_key = queued_conv.control_inputs[0].key
  let queued_state = queued.replace("session", queued_conv)
  let (q_acked_state, _, _) = update(
    queued_state,
    ControlFinished(queued_state.epoch, "session", "task", q_key, Accepted),
    @cmd.Emit(_ => @cmd.none),
    token="token",
    navigation=0,
  )
  let q_acked = q_acked_state.conversations["session"]
  assert_eq(q_acked.submission_sequence, before.submission_sequence)
  assert_eq(q_acked.initial_submission, Some(user_draft))
  assert_eq(q_acked.initial_attachments, [user_attachment])
  assert_eq(q_acked.queue_edit, Some("q-existing"))
  let (q_rejected_state, _, _) = update(
    q_acked_state,
    ControlFinished(
      q_acked_state.epoch,
      "session",
      "task",
      q_key,
      Rejected("busy"),
    ),
    @cmd.Emit(_ => @cmd.none),
    token="token",
    navigation=0,
  )
  let q_rejected = q_rejected_state.conversations["session"]
  assert_eq(q_rejected.initial_submission, Some(user_draft))
  assert_eq(q_rejected.initial_attachments, [user_attachment])
  assert_eq(q_rejected.queue_edit, Some("q-existing"))
  assert_true(q_rejected.notice == Some(ControlRejected("busy")))
  // Queued items in a control snapshot also collapse mention envelopes.
  let snapshot_conv = {
    ..before,
    control: Some({
      ..before.control.unwrap(),
      queue: [{ id: "q1", content: @wire.Content([Text(followup.prompt())]), }],
    }),
  }
  assert_true(
    snapshot_conv.control_context(ready=true)
    is [@composer.QueuedInputPanel(items=[{ content, .. }], ..)] &&
    content.contains("Explain this point") &&
    content.contains("◈Parallel speedup · 50% sequential") &&
    !content.contains("<interactive_answer>"),
  )
}

///|
test "command_result_settlements handles QueueAdd promotion and same-account refresh of unsent outgoing results" {
  let state = controls_fixture()
  let owner = @interop.Cloud(account=state.user_id.unwrap(), session="session")
  let before_conv = state.conversations["session"]
  let stream = before_conv.stream.unwrap()
  // 1. Direct QueueAdd promotion via task_started settles true.
  let queue_action = @composer.FollowupSubmitted(
    identity={ owner, archive_generation: 0, },
    draft={
      task: "<user_shell_command>queued</user_shell_command>",
      mentions: [],
      images: [],
    },
    choice=@composer.QueueNext,
    attachments=[],
  )
  let (queued, _, _) = update(
    state,
    ControlAction(owner, queue_action),
    @cmd.Emit(_ => @cmd.none),
    token="token",
    navigation=0,
  )
  let (queued_conv, found) = queued.conversations["session"].with_preserved_draft(
    before_conv,
    result_id="shell-q",
  )
  assert_true(found)
  let q_id = queued_conv.control_inputs[0].submission_id()
  let queued_state = queued.replace("session", queued_conv)
  let promotion_msg = WatchEvent(
    queued_state.epoch,
    "session",
    stream,
    EngineEvent({
      session_id: "session",
      task_id: "task-2",
      seq: 3,
      kind: "task_started",
      data: { "submission_id": Json(q_id), "previous_task_id": Json("task") },
    }),
  )
  let (promoted, _, _) = update(
    queued_state,
    promotion_msg,
    @cmd.Emit(_ => @cmd.none),
    token="token",
    navigation=0,
  )
  assert_eq(command_result_settlements(queued_state, promoted, promotion_msg), [
    (owner, "shell-q", true),
  ])
  // 2. Same-account AccountChanged recovers unsent outgoing result once;
  //    different account does not; old-epoch ClientToolsReady cannot send.
  let idle_conv : Conversation = {
    ..before_conv,
    generating: false,
    task: None,
    control: None,
    client_tools_ready: false,
    last_seq: Some(1),
    watch_status: Watching,
    loading: false,
    history_required: false,
  }
  let idle = { ..state, client_tools: true, }.replace("session", idle_conv)
  let (deferred, _, _) = update(
    idle,
    Submit(owner, { task: "<out>", mentions: [], images: [], }),
    @cmd.Emit(_ => @cmd.none),
    token="token",
    navigation=0,
    client_tools=true,
  )
  let (tagged_conv, tagged) = deferred.conversations["session"].with_preserved_draft(
    idle_conv,
    result_id="shell-out",
  )
  assert_true(tagged)
  let tagged_state = deferred.replace("session", tagged_conv)
  let refresh_msg = AccountChanged(state.user_id)
  let (refreshed, _, _) = update(
    tagged_state,
    refresh_msg,
    @cmd.Emit(_ => @cmd.none),
    token="new-token",
    navigation=0,
    client_tools=true,
  )
  assert_eq(command_result_settlements(tagged_state, refreshed, refresh_msg), [
    (owner, "shell-out", false),
  ])
  let switch_msg = AccountChanged(Some("other-user"))
  let (switched, _, _) = update(
    tagged_state,
    switch_msg,
    @cmd.Emit(_ => @cmd.none),
    token="other-token",
    navigation=0,
    client_tools=true,
  )
  assert_true(
    command_result_settlements(tagged_state, switched, switch_msg).is_empty(),
  )
  let (stale_ready, _, _) = update(
    refreshed,
    ClientToolsReady(tagged_state.epoch, "session", true),
    @cmd.Emit(_ => @cmd.none),
    token="new-token",
    navigation=0,
    client_tools=true,
  )
  assert_true(stale_ready == refreshed)
}
