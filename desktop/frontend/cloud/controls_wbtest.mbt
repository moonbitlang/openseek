///|
fn controls_fixture() -> State {
  {
    ..State::empty(),
    user_id: Some("account"),
    epoch: 1,
    sessions: [
      {
        id: "session",
        title: None,
        updated_at: None,
        location: Known(Standalone),
        github_resource: None,
        scheduled: false,
        pull_requests: [],
        generating: true,
        archived: false,
        approval: "ask",
        model: @deepseek.V4Flash,
        thinking: @protocol.ThinkingHigh,
      },
    ],
    conversations: {
      "session": {
        ..Conversation::empty(),
        loading: false,
        history_required: false,
        generating: true,
        stream: Some(StreamLease::new()),
        task: Some("task"),
        last_seq: Some(2),
        control: Some({
          active_task_id: Some("task"),
          status: Running,
          paused: false,
          queue: [],
          steers: [],
          compact_queued: false,
          compacting: false,
          questions: None,
          approval: None,
        }),
      },
    },
  }
}

///|
fn controls_submit(state : State, choice : @composer.FollowupChoice) -> State {
  let owner : @interop.ConversationIdentity = Cloud(
    account="account",
    session="session",
  )
  let action = @composer.FollowupSubmitted(
    identity={ owner, archive_generation: 0, },
    draft={ task: "Follow up", mentions: [], images: [], },
    choice~,
    attachments=[],
  )
  let emit : @cmd.Emit[Msg] = _ => @cmd.none
  state
  .update_control(ControlAction(owner, action), emit, Some("token"))
  .unwrap().0
}

///|
test "Cloud stop acceptance keeps running until the authoritative terminal event" {
  let state = controls_fixture()
  let owner : @interop.ConversationIdentity = Cloud(
    account="account",
    session="session",
  )
  let emit : @cmd.Emit[Msg] = _ => @cmd.none
  let (requested, _) = state
    .update_control(
      ControlAction(
        owner,
        @composer.StopRequested(identity={ owner, archive_generation: 0, }),
      ),
      emit,
      Some("token"),
    )
    .unwrap()
  let input = requested.conversations["session"].control_inputs[0]
  let (accepted, _) = requested
    .update_control(
      ControlFinished(1, "session", "task", input.key, Accepted),
      emit,
      Some("token"),
    )
    .unwrap()
  let conversation = accepted.conversations["session"]
  assert_true(conversation.generating)
  assert_true(
    conversation.control_primary_action(@composer.Steer)
    is @composer.Running(can_stop=false, steer_available=false, ..),
  )
  let finished = conversation.control_receipt({
    session_id: "session",
    task_id: "task",
    seq: 3,
    kind: "task_finished",
    data: { "status": "completed" },
  })
  assert_eq(finished.control_inputs.length(), 0)
}

///|
test "Cloud steer receipt before HTTP acceptance acknowledges exactly once and fences old tasks" {
  let state = controls_submit(controls_fixture(), @composer.SteerNow)
  let conversation = state.conversations["session"]
  let id = conversation.control_inputs[0].key
  let event : Event = {
    session_id: "session",
    task_id: "task",
    seq: 3,
    kind: "steer_applied",
    data: { "submission_id": id, "content": "Follow up" },
  }
  assert_true(
    conversation.steer_receipt("old", Some("s"), false) == conversation,
  )
  let received = conversation.steer_receipt(event.task_id, Some(id), false)
  assert_eq(received.submission_sequence, 1)
  assert_eq(received.control_inputs.length(), 0)
  let received_state = state.replace("session", received)
  let emit : @cmd.Emit[Msg] = _ => @cmd.none
  let (late, _) = received_state
    .update_control(
      ControlFinished(1, "session", "task", id, Accepted),
      emit,
      Some("token"),
    )
    .unwrap()
  assert_true(late == received_state)
}

///|
test "Cloud unknown control results retain input while explicit refusal settles it" {
  let state = controls_submit(controls_fixture(), @composer.SteerNow)
  let id = state.conversations["session"].control_inputs[0].key
  let emit : @cmd.Emit[Msg] = _ => @cmd.none
  let (unknown, _) = state
    .update_control(
      ControlFailed(1, "session", "task", id, Unreachable),
      emit,
      Some("token"),
    )
    .unwrap()
  let pending = unknown.conversations["session"]
  assert_eq(pending.control_inputs.length(), 1)
  assert_true(pending.control_inputs[0].unknown)
  assert_eq(pending.submission_sequence, 0)
  let unchanged = pending.control_snapshot(
    Some("task"),
    pending.control.unwrap(),
  )
  assert_eq(unchanged.control_inputs.length(), 1)
  let (refused, _) = unknown
    .update_control(
      ControlFinished(1, "session", "task", id, Rejected("task_not_running")),
      emit,
      Some("token"),
    )
    .unwrap()
  assert_eq(refused.conversations["session"].control_inputs.length(), 0)
  assert_eq(refused.conversations["session"].submission_sequence, 0)
}

///|
test "Cloud dropped queued steer restores its complete editable content" {
  let image = @wire.Image::from_base64(
    media_type="image/gif",
    "R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==",
  )
  let content : @wire.Content = Content([Text("Recover this"), Image(image)])
  let draft = control_draft(content)
  assert_eq(draft.task, "Recover this")
  assert_eq(draft.images.length(), 1)
  assert_eq(prompt_content(draft), content)
  let conversation = {
    ..controls_fixture().conversations["session"],
    control_inputs: [
      {
        task_id: "task",
        key: "queued",
        operation: QueueSteer(id="queued"),
        pdf_edits: [],
        draft: Some(draft),
        source: None,
        attachments: [],
        acknowledged: true,
        unknown: false,
        result_id: None,
        preserve_draft: false,
      },
    ],
  }
  let dropped = conversation.steer_receipt("task", Some("queued"), true)
  assert_eq(dropped.initial_submission, Some(draft))
  assert_eq(dropped.control_inputs.length(), 0)
}

///|
test "Cloud paused queue permits edit and withdrawal but not addition or steering" {
  let state = controls_fixture()
  let conversation = {
    ..state.conversations["session"],
    generating: false,
    control: Some({
      active_task_id: None,
      status: Idle,
      paused: true,
      queue: [{ id: "queue", content: Content([Text("Retained")]), }],
      steers: [],
      compact_queued: false,
      compacting: false,
      questions: None,
      approval: None,
    }),
  }
  let state = state.replace("session", conversation)
  assert_true(
    conversation.control_context()
    is [
      @composer.QueuedInputPanel(
        enabled=true,
        items=[
          {
            state: @composer.Queued(interactive=true, steer_available=false, ..),
            ..
          },
        ],
      ),
    ],
  )
  for choice in [@composer.QueueNext, @composer.SteerNow] {
    assert_true(controls_submit(state, choice) == state)
  }
  let owner : @interop.ConversationIdentity = Cloud(
    account="account",
    session="session",
  )
  let identity : @composer.Identity = { owner, archive_generation: 0, }
  let emit : @cmd.Emit[Msg] = _ => @cmd.none
  let advance = (state : State, action : @composer.Action) => {
    state
    .update_control(ControlAction(owner, action), emit, Some("token"))
    .unwrap().0
  }
  assert_true(
    advance(state, @composer.QueuedInputSteerRequested(identity~, id="queue")) ==
    state,
  )
  let editing = advance(
    state,
    @composer.QueuedInputEditRequested(identity~, id="queue"),
  )
  assert_eq(editing.conversations["session"].queue_edit, Some("queue"))
  assert_true(
    editing.conversations["session"].control_primary_action(@composer.Steer)
    is @composer.SaveQueuedInput(available=true),
  )
  let draft : @composer.Draft = {
    task: "Edited while paused",
    images: [],
    mentions: [],
  }
  let saving = editing
    .update_control(Submit(owner, draft), emit, Some("token"))
    .unwrap().0
  let input = saving.conversations["session"].control_inputs[0]
  assert_eq(input.task_id, "task")
  assert_true(
    input.operation is QueueEdit(id="queue", content~) &&
    content.text() == draft.task,
  )
  assert_true(
    saving.conversations["session"].control_primary_action(@composer.Steer)
    is @composer.SaveQueuedInput(available=false),
  )
  let accepted = saving
    .update_control(
      ControlFinished(1, "session", "task", input.key, Accepted),
      emit,
      Some("token"),
    )
    .unwrap().0
  assert_eq(accepted.conversations["session"].queue_edit, None)
  assert_eq(accepted.conversations["session"].submission_sequence, 1)
  assert_false(accepted.conversations["session"].generating)
  let withdrawing = advance(
    state,
    @composer.QueuedInputDeleteRequested(identity~, id="queue"),
  )
  let withdrawal = withdrawing.conversations["session"].control_inputs[0]
  assert_eq(withdrawal.task_id, "task")
  assert_true(withdrawal.operation is QueueWithdraw(id="queue"))
  let removed = withdrawing.conversations["session"].control_snapshot(
    Some("task"),
    { ..conversation.control.unwrap(), queue: [], },
  )
  assert_true(removed.control_inputs.is_empty())
  assert_true(removed.control.unwrap().paused)
  let sending = metadata_update(
    state,
    Submit(owner, { task: "Explicit next prompt", images: [], mentions: [], }),
  )
  assert_true(sending.conversations["session"].sending)
}

///|
test "Cloud HTTP reconciliation settles inputs without replacing SSE state" {
  let state = controls_submit(controls_fixture(), @composer.QueueNext)
  let conversation = state.conversations["session"]
  let input = conversation.control_inputs[0]
  let snapshot : ControlSnapshot = {
    session_id: "session",
    task_id: Some("task"),
    seq: 3,
    data: {
      active_task_id: Some("task"),
      status: Running,
      paused: false,
      queue: [{ id: input.key, content: Content([Text("Follow up")]), }],
      steers: [],
      compact_queued: false,
      compacting: false,
      questions: None,
      approval: None,
    },
  }
  let emit : @cmd.Emit[Msg] = _ => @cmd.none
  let (checked, _) = state
    .update_control(
      ControlChecked(1, "session", "task", snapshot),
      emit,
      Some("token"),
    )
    .unwrap()
  assert_true(checked.conversations["session"].control == conversation.control)
  assert_eq(checked.conversations["session"].submission_sequence, 1)
  assert_eq(checked.conversations["session"].control_inputs.length(), 1)
  assert_true(checked.conversations["session"].control_inputs[0].acknowledged)
  let streamed = checked.conversations["session"].control_snapshot(
    snapshot.task_id,
    snapshot.data,
  )
  assert_eq(streamed.control_inputs.length(), 0)
}

///|
test "Cloud a late queue edit reply cannot acknowledge the next edit of that item" {
  let state = controls_fixture()
  let item : QueueEntry = { id: "queue", content: Content([Text("First")]), }
  let control = {
    ..state.conversations["session"].control.unwrap(),
    queue: [item],
  }
  let state = state.replace("session", {
    ..state.conversations["session"],
    control: Some(control),
    queue_edit: Some("queue"),
  })
  let owner : @interop.ConversationIdentity = Cloud(
    account="account",
    session="session",
  )
  let emit : @cmd.Emit[Msg] = _ => @cmd.none
  let draft : @composer.Draft = { task: "Second", mentions: [], images: [], }
  let (first, _) = state
    .update_control(Submit(owner, draft), emit, Some("token"))
    .unwrap()
  let first_key = first.conversations["session"].control_inputs[0].key
  let confirmed = first.conversations["session"].control_snapshot(
    Some("task"),
    { ..control, queue: [{ ..item, content: Content([Text("Second")]), }], },
  )
  assert_eq(confirmed.control_inputs.length(), 0)
  let first = first.replace("session", {
    ..confirmed,
    queue_edit: Some("queue"),
  })
  let (second, _) = first
    .update_control(
      Submit(owner, { ..draft, task: "Third", }),
      emit,
      Some("token"),
    )
    .unwrap()
  let second_key = second.conversations["session"].control_inputs[0].key
  assert_true(first_key != second_key)
  let (late, _) = second
    .update_control(
      ControlFinished(1, "session", "task", first_key, Accepted),
      emit,
      Some("token"),
    )
    .unwrap()
  assert_true(late == second)
  assert_eq(late.conversations["session"].control_inputs[0].key, second_key)
  assert_eq(late.conversations["session"].submission_sequence, 1)
}

///|
test "Cloud old-task receipts settle their input without acknowledging a new draft" {
  let state = controls_submit(controls_fixture(), @composer.SteerNow)
  let conversation = state.conversations["session"]
  let input = conversation.control_inputs[0]
  let draft : @composer.Draft = { task: "New draft", mentions: [], images: [], }
  let conversation = {
    ..conversation,
    task: Some("next"),
    initial_submission: Some(draft),
  }
  let received = conversation.steer_receipt("task", Some(input.key), false)
  assert_eq(received.control_inputs.length(), 0)
  assert_eq(received.submission_sequence, conversation.submission_sequence)
  assert_eq(received.initial_submission, Some(draft))
}

///|
test "Cloud failed input preparation is definite and preserves the editable source" {
  let state = controls_submit(controls_fixture(), @composer.SteerNow)
  let id = state.conversations["session"].control_inputs[0].key
  let emit : @cmd.Emit[Msg] = _ => @cmd.none
  let (failed, _) = state
    .update_control(
      ControlPreparationFailed(1, "session", "task", id, InvalidImage),
      emit,
      Some("token"),
    )
    .unwrap()
  assert_eq(failed.conversations["session"].control_inputs.length(), 0)
  assert_eq(failed.conversations["session"].submission_sequence, 0)
  assert_true(
    failed.conversations["session"].notice
    is Some(Notice::Failure(Failure::InvalidImage)),
  )
  let (expired, _) = state
    .update_control(
      ControlPreparationFailed(1, "session", "task", id, Unauthorized),
      emit,
      Some("token"),
    )
    .unwrap()
  assert_true(expired.needs_sign_in)
}

///|
test "Cloud a late acceptance preserves a draft restored after that request began" {
  let state = controls_submit(controls_fixture(), @composer.SteerNow)
  let conversation = state.conversations["session"]
  let input = conversation.control_inputs[0]
  let recovered : @composer.Draft = {
    task: "Recovered input",
    mentions: [],
    images: [],
  }
  let state = state.replace("session", {
    ..conversation,
    initial_submission: Some(recovered),
  })
  let emit : @cmd.Emit[Msg] = _ => @cmd.none
  let (accepted, _) = state
    .update_control(
      ControlFinished(1, "session", "task", input.key, Accepted),
      emit,
      Some("token"),
    )
    .unwrap()
  assert_eq(
    accepted.conversations["session"].initial_submission,
    Some(recovered),
  )
}

///|
test "Cloud disconnected control snapshots retain a read-only queue" {
  let state = controls_fixture()
  let conversation = state.conversations["session"]
  let control = {
    ..conversation.control.unwrap(),
    queue: [{ id: "retained", content: Content([Text("Retained")]), }],
  }
  let conversation = { ..conversation, stream: None, control: Some(control), }
  assert_true(
    conversation.control_primary_action(@composer.Steer)
    is @composer.Send(available=false),
  )
  assert_true(
    conversation.control_context()
    is [
      @composer.QueuedInputPanel(enabled=false, items=[{ id: "retained", .. }]),
    ],
  )
  let state = state.replace("session", conversation)
  let unchanged = controls_submit(state, @composer.SteerNow)
  assert_true(unchanged == state)
}

///|
fn approval_snapshot(
  state : State,
  seq : Int32,
  approval : ControlApproval?,
) -> State {
  let conversation = state.conversations["session"]
  let (next, _, _) = update(
    state,
    WatchEvent(
      state.epoch,
      "session",
      conversation.stream.unwrap(),
      Snapshot({
        session_id: "session",
        task_id: Some("task"),
        seq,
        data: { ..conversation.control.unwrap(), approval, },
      }),
    ),
    _ => @cmd.none,
    token="token",
    navigation=0,
  )
  next
}

///|
fn approval_answer(
  state : State,
  allow : Bool,
  id~ : String = "approval-1",
) -> State {
  let owner : @interop.ConversationIdentity = Cloud(
    account="account",
    session="session",
  )
  state
  .update_control(
    ControlAction(
      owner,
      @composer.ApprovalAnswered(
        id~,
        identity={ owner, archive_generation: 0, },
        allow~,
      ),
    ),
    _ => @cmd.none,
    Some("token"),
  )
  .unwrap().0
}

///|
fn approval_card(conversation : Conversation) -> @composer.ApprovalNotice? {
  match conversation.control_context() {
    [@composer.ApprovalRequest(notice), ..] => Some(notice)
    _ => None
  }
}

///|
let approval_question : ControlApproval = {
  id: "approval-1",
  tool_name: "shell",
  detail: "run rm -rf build",
  body: None,
}

///|
test "Cloud approval cards come from the control snapshot ahead of other notices" {
  let state = controls_fixture()
  assert_true(approval_card(state.conversations["session"]) is None)
  let asked = approval_snapshot(
    controls_submit(state, @composer.QueueNext),
    3,
    Some(approval_question),
  )
  let conversation = asked.conversations["session"]
  assert_true(conversation.awaits_approval())
  assert_true(
    approval_card(conversation) ==
    Some({
      id: "approval-1",
      tool_name: "shell",
      detail: "run rm -rf build",
      target_label: None,
      body: None,
      answered: false,
    }),
  )
  // The queued follow-up still shows, after the question the turn waits on.
  assert_true(
    conversation.control_context() is [_, @composer.QueuedInputPanel(..), ..],
  )
  // Settling the question in the snapshot removes the card.
  let settled = approval_snapshot(asked, 4, None)
  assert_true(approval_card(settled.conversations["session"]) is None)
  assert_false(settled.conversations["session"].awaits_approval())
}

///|
test "answering a Cloud approval sends one command and keeps the card answered until the snapshot settles it" {
  let asked = approval_snapshot(controls_fixture(), 3, Some(approval_question))
  let answered = approval_answer(asked, false)
  let conversation = answered.conversations["session"]
  guard conversation.control_inputs is [input] else {
    fail("expected one approval command")
  }
  assert_true(input.task_id == "task")
  assert_true(input.operation == Approve(id="approval-1", allow=false))
  assert_true(approval_card(conversation) is Some({ answered: true, .. }))
  assert_false(conversation.awaits_approval())
  // A second click on an answered card sends nothing.
  assert_true(approval_answer(answered, true) == answered)
  assert_true(approval_answer(answered, false) == answered)
  let (accepted, _) = answered
    .update_control(
      ControlFinished(1, "session", "task", input.key, Accepted),
      _ => @cmd.none,
      Some("token"),
    )
    .unwrap()
  let conversation = accepted.conversations["session"]
  assert_true(conversation.control_inputs.is_empty())
  assert_true(approval_card(conversation) is Some({ answered: true, .. }))
  assert_true(approval_answer(accepted, true) == accepted)
  // A snapshot published before the answer arrived keeps the card answered.
  let replayed = approval_snapshot(accepted, 4, Some(approval_question))
  assert_true(
    approval_card(replayed.conversations["session"])
    is Some({ answered: true, .. }),
  )
  let settled = approval_snapshot(replayed, 5, None)
  assert_true(approval_card(settled.conversations["session"]) is None)
  assert_true(settled.conversations["session"].approval_answered is None)
  // The engine's next question is a new card, open to answer.
  let next = approval_snapshot(
    settled,
    6,
    Some({ ..approval_question, id: "approval-2", }),
  )
  assert_true(next.conversations["session"].awaits_approval())
  assert_true(approval_answer(next, true) == next)
  assert_true(
    approval_answer(next, true, id="approval-2").conversations["session"].control_inputs
    is [{ operation: Approve(id="approval-2", allow=true), .. }],
  )
}

///|
test "a refused or undelivered Cloud approval answer returns the card to the person" {
  let asked = approval_snapshot(controls_fixture(), 3, Some(approval_question))
  let answered = approval_answer(asked, true)
  let key = answered.conversations["session"].control_inputs[0].key
  let replies : Array[Msg] = [
    ControlFinished(1, "session", "task", key, Rejected("task_not_running")),
    ControlFailed(1, "session", "task", key, Unreachable),
    ControlFailed(1, "session", "task", key, Unauthorized),
  ]
  for reply in replies {
    let (returned, _) = answered
      .update_control(reply, _ => @cmd.none, Some("token"))
      .unwrap()
    let conversation = returned.conversations["session"]
    assert_true(conversation.control_inputs.is_empty())
    assert_true(conversation.awaits_approval())
    assert_true(approval_card(conversation) is Some({ answered: false, .. }))
    assert_true(conversation.notice is Some(_))
    assert_eq(
      returned.needs_sign_in,
      reply is ControlFailed(_, _, _, _, Unauthorized),
    )
  }
  let (refused, _) = answered
    .update_control(replies[0], _ => @cmd.none, Some("token"))
    .unwrap()
  assert_true(
    refused.conversations["session"].notice
    is Some(AnswerRejected("task_not_running")),
  )
  // The person may answer again; the server fences it to the question.
  assert_true(
    approval_answer(refused, false).conversations["session"].control_inputs
    is [{ operation: Approve(id="approval-1", allow=false), .. }],
  )
  // A late reply for another task or epoch changes nothing.
  for
    stale in [
      ControlFinished(1, "session", "other", key, Rejected("late")),
      ControlFinished(0, "session", "task", key, Rejected("late")),
    ] {
    let (unchanged, _) = answered
      .update_control(stale, _ => @cmd.none, Some("token"))
      .unwrap()
    assert_true(unchanged == answered)
  }
}

///|
test "Cloud approval answers need the question's task to be running" {
  let state = controls_fixture()
  // No question is pending.
  assert_true(approval_answer(state, true) == state)
  let asked = approval_snapshot(state, 3, Some(approval_question))
  let conversation = asked.conversations["session"]
  let stopping = asked.replace("session", {
    ..conversation,
    control: conversation.control.map(control => {
      ..control,
      status: Stopping,
    }),
  })
  assert_true(approval_answer(stopping, true) == stopping)
  let other = asked.replace("session", { ..conversation, task: Some("other"), })
  assert_true(approval_answer(other, true) == other)
}

///|
test "only a question a live snapshot newly publishes is reported" {
  let state = controls_fixture()
  let before = state.conversations["session"]
  let asked = approval_snapshot(state, 3, Some(approval_question))
  let after = asked.conversations["session"]
  assert_true(after.published_approval(before) == Some(approval_question))
  assert_true(after.published_approval(after) is None)
  // A baseline snapshot recovers a question asked while this client was away.
  assert_true(after.published_approval({ ..before, last_seq: None, }) is None)
  let answered = approval_answer(asked, true).conversations["session"]
  assert_true(answered.published_approval(before) is None)
}

///|
test "partial or older Cloud control snapshots cannot revive or lose questions" {
  let conversation = controls_fixture().conversations["session"]
  let control = {
    ..conversation.control.unwrap(),
    status: Running,
    active_task_id: Some("asking"),
  }
  let pending : @protocol.UserQuestionSnapshot = {
    generation: 4,
    requests: [
      {
        id: "request",
        session: "session",
        questions: [{ id: "q", title: "Which?", options: None, }],
      },
    ],
  }
  let with_question = conversation.control_snapshot(None, {
    ..control,
    questions: Some(pending),
  })
  assert_true(with_question.questions.awaits_answer("session"))
  assert_true(
    with_question.control_snapshot(None, control).questions.awaits_answer(
      "session",
    ),
  )
  for status in [Stopping, Idle] {
    let ended = with_question.control_snapshot(None, {
      ..control,
      status,
      questions: Some(pending),
    })
    assert_false(ended.questions.awaits_answer("session"))
  }
  let other = with_question.control_snapshot(None, {
    ..control,
    active_task_id: Some("next"),
  })
  assert_false(other.questions.awaits_answer("session"))
  let answered = with_question.control_snapshot(None, {
    ..control,
    questions: Some({ generation: 5, requests: [], }),
  })
  assert_false(
    answered.control_snapshot(None, { ..control, questions: Some(pending), }).questions.awaits_answer(
      "session",
    ),
  )
}

///|
fn pending_title_edit() -> @mention_context.PdfManualEdit {
  {
    pdf: "deck.pdf",
    block_id: Some("title"),
    typst_sources: [],
    page: 1,
    original: "A",
    updated: "B",
  }
}

///|
test "PDF edits without a known source follow the submitted snapshot until acknowledged" {
  let state = controls_fixture()
  let edit = pending_title_edit()
  let state = state.replace("session", {
    ..state.conversations["session"],
    pdf_manual_edits: [edit],
  })
  let sent = controls_submit(state, SteerNow).conversations["session"]
  let input = sent.control_inputs[0]
  guard input.operation is Steer(content~, ..) else { fail("missing steer") }
  assert_eq(
    @mention_context.split_pdf_manual_edits(content.text()),
    ([edit], "Follow up"),
  )
  assert_eq(sent.pdf_manual_edits, [edit])
  assert_true(sent.acknowledge_control(input.key).pdf_manual_edits.is_empty())
  let newer = { ..edit, original: edit.updated, updated: edit.original, }
  let pending = sent.with_pdf_edit(Pending(newer))
  assert_eq(pending.acknowledge_control(input.key).pdf_manual_edits, [newer])
  let rejected = pending.reject_control(input.key, None)
  let draft : @composer.Draft = { task: "Retry", images: [], mentions: [], }
  assert_eq(rejected.prompt_content(draft).text(), "Retry")
  // The original and a later redo can be identical. Only the original was sent.
  let redone = pending.with_pdf_edit(Pending(edit))
  assert_eq(redone.acknowledge_control(input.key).pdf_manual_edits, [])
  // A source write can settle multiple unmerged transitions before the receipt.
  let synced = pending.with_pdf_edit(Synced({ ..edit, updated: "Final", }))
  assert_eq(synced.pdf_manual_edits, [])
}

///|
test "Cloud prompt admission preserves later PDF edits after a partial source sync" {
  let state = controls_fixture()
  let conv = state.conversations["session"]
  let first = pending_title_edit()
  let second = { ..first, block_id: Some("second"), }
  let idle = state.replace("session", {
    ..conv,
    generating: false,
    control: Some({
      ..conv.control.unwrap(),
      active_task_id: None,
      status: Idle,
    }),
    pdf_manual_edits: [first, second],
  })
  let owner = @interop.Cloud(account="account", session="session")
  let (sent, _, _) = update(
    idle,
    Submit(owner, { task: "Continue", images: [], mentions: [], }),
    @cmd.Emit(_ => @cmd.none),
    token="token",
    navigation=0,
  )
  let later = { ..second, original: "B", updated: "C", }
  let (admitted, ok) = sent.conversations["session"]
    .with_pdf_edit(Synced({ ..first, original: "B", updated: "C", }))
    .with_pdf_edit(Pending(later))
    .admit_prompt(Some("next"))
  assert_true(ok)
  assert_eq(admitted.pdf_manual_edits, [later])
}

///|
test "Cloud queue edits acknowledge the original PDF snapshot even when the prompt cancels or combines it" {
  let state = controls_fixture()
  let conv = state.conversations["session"]
  let prior = pending_title_edit()
  let content = prompt_content({ task: "Queued", images: [], mentions: [], }, pdf_edits=[
    prior,
  ])
  assert_eq(control_draft(content).task, "Queued")
  let owner : @interop.ConversationIdentity = Cloud(
    account="account",
    session="session",
  )
  let emit : @cmd.Emit[Msg] = _ => @cmd.none
  for updated in ["A", "C"] {
    let current = { ..prior, original: "B", updated, }
    let editing = state.replace("session", {
      ..conv,
      control: Some({ ..conv.control.unwrap(), queue: [{ id: "q", content, }], }),
      queue_edit: Some("q"),
      pdf_manual_edits: [current],
    })
    let draft : @composer.Draft = { task: "Revised", images: [], mentions: [], }
    let sent = editing
      .update_control(Submit(owner, draft), emit, Some("token"))
      .unwrap().0.conversations["session"]
    let input = sent.control_inputs[0]
    guard input.operation is QueueEdit(content~, ..) else {
      fail("missing queue edit")
    }
    let expected = if updated == "A" { [] } else { [{ ..prior, updated, }] }
    assert_eq(
      @mention_context.split_pdf_manual_edits(content.text()),
      (expected, "Revised"),
    )
    assert_eq(sent.reject_control(input.key, None).pdf_manual_edits, [current])
    assert_eq(sent.acknowledge_control(input.key).pdf_manual_edits, [])
  }
}
