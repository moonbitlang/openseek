///|
test "terminal control results do not consume or restore the user's editable draft" {
  let state = controls_fixture()
  let owner = @interop.Cloud(account=state.user_id.unwrap(), session="session")
  let before = state.conversations["session"]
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
  let (pending, found) = pending.conversations["session"].with_command_result(
    before, "command",
  )
  assert_true(found)
  let input = pending.control_inputs[0]
  let accepted = pending.acknowledge_control(input.key)
  assert_eq(accepted.submission_sequence, before.submission_sequence)
  let rejected = accepted.reject_control(
    input.key,
    Some(EngineDetail("rejected")),
  )
  assert_eq(rejected.initial_submission, before.initial_submission)
}

///|
test "Cloud submits InteractiveAnswer mentions and preserves drafts on programmatic follow-ups" {
  let base = controls_fixture()
  let owner = @interop.Cloud(account=base.user_id.unwrap(), session="session")
  let user_draft : @composer.Draft = {
    task: "Unsent user draft",
    mentions: [],
    images: [],
  }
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
    Submit(owner, followup_draft),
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
  // Admission leaves submission_sequence and initial_submission untouched.
  let (admitted, ok) = preserved.admit_prompt(Some("task-new"))
  assert_true(ok)
  assert_eq(admitted.submission_sequence, idle_conv.submission_sequence)
  assert_eq(admitted.initial_submission, Some(user_draft))

  // Deferred client-tools outgoing prompt also propagates preserve_draft.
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
  )
  assert_true(deferred_found)
  assert_true(
    deferred_conv.outgoing
    is Some({ input: Prompt(preserve_draft=true, ..), .. }),
  )
  let (sent_after_ready, _) = deferred
    .replace("session", { ..deferred_conv, client_tools_ready: true, })
    .send_pending("session", Some("token"), @cmd.Emit(_ => @cmd.none))
  assert_true(
    sent_after_ready.conversations["session"].pending
    is Some({ result_id: None, preserve_draft: true, .. }),
  )

  // Re-sending an identical follow-up after an unpreserved prior failure still
  // marks preserve_draft via send_request progression.
  let prior_failed = {
    ..after_submit,
    sending: false,
    history_required: false,
  }
  let (resent, _, _) = update(
    submitted.replace("session", prior_failed),
    Submit(owner, followup_draft),
    @cmd.Emit(_ => @cmd.none),
    token="token",
    navigation=0,
  )
  let (resent_preserved, resent_found) = resent.conversations["session"].with_preserved_draft(
    prior_failed,
  )
  assert_true(resent_found)
  assert_true(
    resent_preserved.pending
    is Some({ result_id: None, preserve_draft: true, .. }),
  )
}

///|
test "Cloud steer and queue previews render InteractiveAnswer chips instead of raw envelopes" {
  let state = controls_fixture()
  let owner = @interop.Cloud(account=state.user_id.unwrap(), session="session")
  let user_draft : @composer.Draft = {
    task: "Keep typing",
    mentions: [],
    images: [],
  }
  let before = {
    ..state.conversations["session"],
    initial_submission: Some(user_draft),
  }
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
  let action = @composer.FollowupSubmitted(
    identity={ owner, archive_generation: 0, },
    draft=followup,
    choice=@composer.SteerNow,
    attachments=[],
  )
  let (steered, _, _) = update(
    state,
    ControlAction(owner, action),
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
  // Pending steer preview collapses the <interactive_answer> envelope.
  assert_true(
    steered_conv.control_context()
    is [@composer.PendingSteerPanel(items=[{ content, .. }])] &&
    content.contains("Explain this point") &&
    content.contains("◈Parallel speedup · 50% sequential") &&
    !content.contains("<interactive_answer>"),
  )
  // Queued items in the control snapshot also collapse mention envelopes.
  let queued_conv = {
    ..before,
    control: Some({
      ..before.control.unwrap(),
      queue: [{ id: "q1", content: @wire.Content([Text(followup.prompt())]), }],
    }),
  }
  assert_true(
    queued_conv.control_context()
    is [@composer.QueuedInputPanel(items=[{ content, .. }], ..)] &&
    content.contains("Explain this point") &&
    content.contains("◈Parallel speedup · 50% sequential") &&
    !content.contains("<interactive_answer>"),
  )
  // Acknowledging and rejecting a programmatic steer never touches user_draft.
  let key = steered_conv.control_inputs[0].key
  let acked = steered_conv.acknowledge_control(key)
  assert_eq(acked.submission_sequence, before.submission_sequence)
  assert_eq(acked.initial_submission, Some(user_draft))
  let rejected = acked.reject_control(key, Some(ControlRejected("busy")))
  assert_eq(rejected.initial_submission, Some(user_draft))
  assert_true(rejected.notice == Some(ControlRejected("busy")))
}
