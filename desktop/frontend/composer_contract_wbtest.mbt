///|
test "composer input is a projection instead of the root model" {
  let mention : Mention = { ref_: Skill(name="review"), range: None, }
  let model = test_model().replace_conversation({
    ..test_conversation(),
    task: "local draft",
    mentions: [mention],
  })
  let input = model.composer_input()
  inspect(input.identity.owner.session(), content="desktop-test")
  inspect(input.draft.task, content="local draft")
  assert_true(input.draft.mentions == [mention])
  assert_eq(input.identity.archive_generation, 0)
}

///|
test "the composer retains the active turn identity without progress display" {
  let running = running_model()
  guard running.active_conversation() is Some(conv) else {
    fail("expected a running conversation")
  }
  assert_eq(
    running.composer_input().turn_id,
    match conv.run {
      Open(run_id~, ..) => Some(run_id)
      _ => None
    },
  )
  let idle = running.replace_conversation({ ..conv, run: NoRun(ended=None), })
  assert_eq(idle.composer_input().turn_id, None)
}

///|
test "composer submission stays bound to its originating conversation" {
  let origin = test_conversation()
  let visible = empty_conversation(
    @interop.ChannelId::Local,
    "visible-session",
    @interop.ChannelId::Local.test_project(),
  )
  let model = {
    ..test_model(),
    active_session: visible.session_id,
    conversations: [origin, visible],
  }
  let identity : @composer.Identity = {
    owner: @interop.Host({
      channel: @interop.ChannelId::Local,
      session: origin.session_id,
    }),
    archive_generation: 0,
  }
  let (_, submitted) = update(
    test_dispatch(),
    ComposerAction(
      @composer.DraftSubmitted(identity~, draft={
        images: [],
        task: "send to origin",
        mentions: [],
      }),
    ),
    model,
  )
  // Running the root operation may temporarily select the owner, but the
  // user's visible navigation is restored before the action returns.
  inspect(submitted.active_session, content="visible-session")
  guard submitted.find_conversation(
      @interop.ChannelId::Local,
      origin.session_id,
    )
    is Some(origin_after) else {
    fail("the originating conversation disappeared")
  }
  guard submitted.find_conversation(
      @interop.ChannelId::Local,
      visible.session_id,
    )
    is Some(visible_after) else {
    fail("the visible conversation disappeared")
  }
  assert_true(origin_after.run is Starting(..))
  assert_false(visible_after.run is Starting(..))
}

///|
test "annotation-only composer submission starts its conversation" {
  let model = test_model()
  let identity : @composer.Identity = {
    owner: @interop.Host({
      channel: @interop.ChannelId::Local,
      session: model.active().session_id,
    }),
    archive_generation: 0,
  }
  let mention : Mention = {
    ref_: @mention_context.Annotation(
      file="bench/bench.mbt",
      start_line=69,
      end_line=69,
      quote="bench()",
      comment="inspect this selection",
      side=@mention_context.WorkingRevision,
    ),
    range: Some(@common.Range(69, 1, 69, 1)),
  }
  let (_, submitted) = update(
    test_dispatch(),
    ComposerAction(
      @composer.DraftSubmitted(identity~, draft={
        images: [],
        task: "",
        mentions: [mention],
      }),
    ),
    model,
  )
  assert_true(submitted.active().run is Starting(..))
  assert_true(submitted.active().task.is_empty())
  assert_true(submitted.active().mentions.is_empty())
  guard submitted.active().pending_prompt is Some(pending) else {
    fail("expected the annotation-only submission to be in flight")
  }
  // The chips alone make a non-empty prompt: the envelope is itself valid
  // content, which is what lets an annotation be sent with no typed text.
  // Built from the entry actually in flight, not from a literal beside it —
  // otherwise this asserts on a value the test made up.
  assert_true(pending.mentions == [mention])
  let sent = @composer.Draft::{
    images: [],
    task: pending.draft,
    mentions: pending.mentions,
  }.prompt()
  assert_true(sent.contains("<user_mentions>"))
  assert_true(sent.contains("bench/bench.mbt"))
}

///|
test "a background retirement expires old actions without poisoning a reopened id" {
  let owner : @interop.ConversationKey = {
    channel: @interop.ChannelId::Local,
    session: "desktop-test",
  }
  let model = {
    ..test_model(),
    composer_entry_changes: [@composer.Retire(@interop.Host(owner))],
  }
  assert_true(
    model.conversation_for_composer_action({
      owner: @interop.Host(owner),
      archive_generation: 0,
    })
    is None,
  )
  assert_true(
    model.conversation_for_composer_action({
      owner: @interop.Host(owner),
      archive_generation: 1,
    })
    is Some(_),
  )
}

///|
test "composer follow-up overrides route the message without changing the default" {
  for
    (choice, default) in [
      (@composer.QueueNext, FollowupSteer),
      (@composer.SteerNow, FollowupQueue),
    ] {
    let model = running_model().with_host_endpoint(followup_behavior=default)
    let identity = model.composer_input().identity
    let (_, submitted) = update(
      test_dispatch(),
      ComposerAction(
        @composer.FollowupSubmitted(
          identity~,
          draft={ images: [], task: "one message", mentions: [], },
          attachments=[],
          choice~,
        ),
      ),
      model,
    )
    assert_true(submitted.followup_behavior() == default)
    let conv = submitted.active()
    assert_eq(conv.pending_steers.length(), 1)
    match choice {
      @composer.QueueNext => {
        assert_true(conv.pending_steers[0].behavior is FollowupQueue)
        assert_eq(conv.queued_inputs.length(), 1)
      }
      @composer.SteerNow => {
        assert_true(conv.pending_steers[0].behavior is FollowupSteer)
        assert_true(conv.queued_inputs.is_empty())
      }
    }
  }
}

///|
test "queued save rejects duplicate actions and unlocks after rejection" {
  let model = running_model()
  let conv = {
    ..model.active(),
    queued_inputs: [{ id: "queued", content: "original", images: [], }],
    queue_edit: Some(Editing(id="queued")),
    task: "saved revision",
  }
  let model = model.replace_conversation(conv)
  let (_, saving) = update(test_dispatch(), Send, model)
  assert_true(saving.active().saving_queue_edit())
  assert_true(saving.composer_input().presentation.disabled)
  let (_, duplicate) = update(
    test_dispatch(),
    ComposerAction(
      @composer.DraftSubmitted(identity=saving.composer_input().identity, draft={
        task: "unsent revision",
        images: [],
        mentions: [],
      }),
    ),
    saving,
  )
  assert_eq(duplicate.active().task, "saved revision")
  assert_eq(duplicate.submission_sequence, saving.submission_sequence)
  guard saving.active().queue_edit is Some(Saving(id~, run_id~, ..)) else {
    fail("expected a pending queued save")
  }
  let (_, failed) = update(
    test_dispatch(),
    FromDevice(
      conv.device,
      QueueEditRejected(
        session=conv.session_id,
        id~,
        run_id~,
        message="save failed",
      ),
    ),
    duplicate,
  )
  assert_eq(failed.active().task, "saved revision")
  assert_true(
    failed.active().queue_edit is Some(Editing(id=failed_id)) && failed_id == id,
  )
  assert_false(failed.composer_input().presentation.disabled)
  let (_, retry) = update(test_dispatch(), Send, failed)
  assert_true(retry.active().saving_queue_edit())
}

///|
test "queued save settles after its item is consumed without unlocking early" {
  let model = running_model()
  let conv = {
    ..model.active(),
    queued_inputs: [{ id: "queued", content: "original", images: [], }],
    queue_edit: Some(Editing(id="queued")),
    task: "saved revision",
  }
  let (_, saving) = update(
    test_dispatch(),
    Send,
    model.replace_conversation(conv),
  )
  guard saving.active().queue_edit is Some(Saving(id~, run_id~, ..)) else {
    fail("expected a pending queued save")
  }
  let (consumed, _) = saving.active().remove_queued_input(id)
  assert_true(consumed.saving_queue_edit())
  let (_, accepted) = update(
    test_dispatch(),
    FromDevice(
      conv.device,
      QueueAccepted(
        session=conv.session_id,
        action=QueueEdit(id~, text="saved revision", images=[]),
        run_id~,
      ),
    ),
    saving.replace_conversation(consumed),
  )
  assert_true(accepted.active().queue_edit is None)
  assert_eq(accepted.active().task, "")
  assert_true(accepted.active().queued_inputs.is_empty())
  assert_false(accepted.composer_input().presentation.disabled)
  assert_eq(accepted.submission_sequence, saving.submission_sequence + 1)
}

///|
test "queued save clears its snapshot but retains context added by the editor" {
  let submitted : Mention = { ref_: Skill(name="review"), range: None, }
  let base = running_model()
  let base = base.replace_conversation({
    ..base.active(),
    queued_inputs: [{ id: "queued", content: "original", images: [], }],
    queue_edit: Some(Editing(id="queued")),
    task: "saved revision",
    mentions: [submitted],
  })
  let (_, saving) = update(test_dispatch(), Send, base)
  guard saving.active().queue_edit is Some(Saving(id~, run_id~, ..)) else {
    fail("expected a pending queued save")
  }
  let (_, annotated) = update(
    test_dispatch(),
    FileEditor(
      EditorCommentAdded(
        resource=@fileeditor.ModelUri::of(
          @interop.ChannelId::Local.test_resource("/work/project/src/main.mbt"),
        ),
        file=Relative("src/main.mbt"),
        range=@common.Range(5, 1, 6, 3),
        quote="fn parse() {",
        comment="Context added during save",
        feedback_id="queued-save-context",
      ),
    ),
    saving,
  )
  assert_eq(annotated.active().mentions.length(), 2)
  let added = annotated.active().mentions[1]
  let msg : Msg = FromDevice(
    annotated.active().device,
    QueueAccepted(
      session=annotated.active().session_id,
      action=QueueEdit(id~, text="saved revision", images=[]),
      run_id~,
    ),
  )
  let (_, accepted) = update(test_dispatch(), msg, annotated)
  let (_, repeated) = update(test_dispatch(), msg, annotated)
  assert_eq(accepted.active().mentions, [added])
  assert_eq(repeated.active().mentions, [added])
  assert_eq(accepted.active().task, "")
  assert_eq(repeated.active().task, "")
  assert_true(accepted.active().queue_edit is None)
  assert_true(repeated.active().queue_edit is None)
  assert_eq(accepted.submission_sequence, saving.submission_sequence + 1)
  assert_eq(repeated.submission_sequence, accepted.submission_sequence)
  assert_eq(annotated.active().mentions, [submitted, added])
  assert_eq(saving.active().mentions, [submitted])
}

///|
test "MoonBit 365 provider enables images for DeepSeek Flash but not Pro" {
  let (_, moonbit_ready) = update_dev(
    test_dispatch(),
    HostSettingsLoaded(
      moonbit365_host_settings(signed_in=true),
      connection_generation=None,
    ),
    test_model(),
  )
  let flash = moonbit_ready.replace_conversation({
    ..test_conversation(),
    engine_model: Deepseek(V4Flash),
  })
  assert_true(flash.composer_input().presentation.images_enabled)
  let pro = moonbit_ready.replace_conversation({
    ..test_conversation(),
    engine_model: Deepseek(V4Pro),
  })
  assert_false(pro.composer_input().presentation.images_enabled)
  let openrouter_flash = flash.with_host_endpoint(
    provider=OpenRouter,
    openrouter_key_saved=true,
  )
  assert_false(openrouter_flash.composer_input().presentation.disabled)
  assert_false(openrouter_flash.composer_input().presentation.images_enabled)
}

///|
test "Host composer is disabled while a turn is Starting and unlocks when Open or rejected" {
  let base = test_model()
  assert_false(base.composer_input().presentation.disabled)
  let (_, starting) = update(
    test_dispatch(),
    ComposerAction(
      @composer.DraftSubmitted(identity=base.composer_input().identity, draft={
        task: "First host turn",
        images: [],
        mentions: [],
      }),
    ),
    base,
  )
  guard starting.active().run is Starting(submission_id~) else {
    fail("expected host conversation to be Starting")
  }
  assert_true(starting.composer_input().presentation.disabled)
  let with_goal = starting.replace_conversation({
    ..starting.active(),
    controls: starting.active().controls.restore_goal(
      Some({ text: "Ship it", blocked: None, }),
      [],
    ),
  })
  let (_, edit_ignored) = update(
    test_dispatch(),
    ComposerAction(
      @composer.GoalEditStarted(identity=with_goal.composer_input().identity),
    ),
    with_goal,
  )
  assert_true(edit_ignored.active().controls.edit is None)
  let (_, clear_ignored) = update(
    test_dispatch(),
    ComposerAction(
      @composer.GoalCleared(identity=with_goal.composer_input().identity),
    ),
    with_goal,
  )
  assert_true(clear_ignored.active().controls.pending is None)
  let (_, opened) = update_dev(
    test_dispatch(),
    Started(
      session=starting.active().session_id,
      run_id="run-1",
      model=starting.active().engine_model,
      max_steps=10,
      session_root=None,
      submission_id=Some(submission_id),
    ),
    starting,
  )
  assert_false(opened.composer_input().presentation.disabled)
  let (_, rejected) = update_dev(
    test_dispatch(),
    StartRejected(
      session=starting.active().session_id,
      submission_id~,
      message="refused",
    ),
    starting,
  )
  assert_false(rejected.composer_input().presentation.disabled)
  // Subsequent turns lock the composer while Starting as well.
  let (_, finished) = update_dev(
    test_dispatch(),
    Finished(run_id="run-1", status="ok", answer=None),
    opened,
  )
  assert_false(finished.composer_input().presentation.disabled)
  let (_, second_starting) = update(
    test_dispatch(),
    ComposerAction(
      @composer.DraftSubmitted(identity=finished.composer_input().identity, draft={
        task: "Second host turn",
        images: [],
        mentions: [],
      }),
    ),
    finished,
  )
  assert_true(second_starting.active().run is Starting(..))
  assert_true(second_starting.composer_input().presentation.disabled)
}

///|
test "editing a queued Cloud message omits /feedback from slash commands" {
  let base = integrated_cloud_model()
  assert_true(
    base.composer_input().slash_commands.any(cmd => cmd.command == "feedback"),
  )
  assert_true(base.composer_input().shell is @composer.ShellAvailable)
  let control : @cloud.ControlState = @json.from_json({
    "active_task_id": "task-1",
    "status": "running",
    "paused": false,
    "queue": [{ "id": "queued-1", "content": "original queued prompt" }],
    "steers": [],
  })
  let conversations = base.cloud.conversations.copy()
  conversations["cloud-a"] = {
    ..conversations["cloud-a"],
    control: Some(control),
    task: Some("task-1"),
    generating: true,
    queue_edit: Some("queued-1"),
  }
  let editing = { ..base, cloud: { ..base.cloud, conversations, }, }
  let input = editing.composer_input()
  assert_false(input.slash_commands.any(cmd => cmd.command == "feedback"))
  assert_true(input.slash_commands.any(cmd => cmd.command == "goal"))
  assert_true(input.shell is @composer.ShellOff)
  // Host queued edits enforce the same boundary.
  let host = running_model()
  assert_true(
    host.composer_input().slash_commands.any(cmd => cmd.command == "feedback"),
  )
  let host_editing = host.replace_conversation({
    ..host.active(),
    queued_inputs: [{ id: "queued", content: "original", images: [], }],
    queue_edit: Some(Editing(id="queued")),
  })
  assert_false(
    host_editing.composer_input().slash_commands.any(cmd => {
      cmd.command == "feedback"
    }),
  )
  assert_true(host_editing.composer_input().shell is @composer.ShellOff)
}

///|
fn large_semantic_reference(
  id : String,
  pattern : String,
) -> @mention_context.SemanticSearchReference {
  {
    id,
    root: "/work/project",
    patterns: [pattern],
    include_glob: "",
    exclude_glob: "",
    matches: [
      {
        rule_id: "rule-1",
        description: Some("match"),
        file: "src/main.mbt",
        start_line: 1,
        start_column: 1,
        end_line: 1,
        end_column: 10,
        matched_source: "x".repeat(25000),
      },
    ],
  }
}

///|
fn small_semantic_reference(
  id : String,
  pattern : String,
) -> @mention_context.SemanticSearchReference {
  {
    id,
    root: "/work/project",
    patterns: [pattern],
    include_glob: "",
    exclude_glob: "",
    matches: [
      {
        rule_id: "rule-2",
        description: None,
        file: "src/other.mbt",
        start_line: 2,
        start_column: 1,
        end_line: 2,
        end_column: 8,
        matched_source: "let x = 1",
      },
    ],
  }
}

///|
test "large semantic preparation preserves concurrent selection changes across failure and retry" {
  let ref1 = large_semantic_reference("sem-1", "fn first")
  assert_false(ref1.is_inlineable())
  let ref2 = small_semantic_reference("sem-2", "fn second")
  let mention1 : Mention = {
    ref_: @mention_context.SemanticSearch(ref1),
    range: None,
  }
  let mention2 : Mention = {
    ref_: @mention_context.SemanticSearch(ref2),
    range: None,
  }
  let base = test_model()
  let owner : @interop.ConversationKey = {
    channel: @interop.ChannelId::Local,
    session: base.active().session_id,
  }
  let (_, preparing) = update(
    test_dispatch(),
    ComposerAction(
      @composer.DraftSubmitted(identity=base.composer_input().identity, draft={
        task: "first attempt",
        images: [],
        mentions: [mention1],
      }),
    ),
    base,
  )
  guard preparing.active().pending_semantic_submission is Some(pending1) else {
    fail("expected large semantic selection to enter pending preparation")
  }
  assert_true(preparing.composer_input().presentation.disabled)
  // User changes the live Search selection while preparation is in flight.
  let (_, changed) = update(
    test_dispatch(),
    FileEditor(
      @fileeditor.SemanticSelectionChanged(owner~, reference=Some(ref2)),
    ),
    preparing,
  )
  assert_eq(changed.active().mentions, [mention2])
  // Failed preparation unlocks the composer and keeps the latest selection.
  let (_, failed) = update(
    test_dispatch(),
    SemanticSelectionMaterializationFailed(
      owner~,
      submission_id=pending1.submission_id,
      message="disk full",
    ),
    changed,
  )
  assert_true(failed.active().pending_semantic_submission is None)
  assert_false(failed.composer_input().presentation.disabled)
  assert_eq(failed.active().mentions, [mention2])
  assert_eq(failed.notifications.length(), 1)
  // Retry captures a fresh frozen draft; concurrent selection changes survive.
  let (_, retrying) = update(
    test_dispatch(),
    ComposerAction(
      @composer.DraftSubmitted(identity=failed.composer_input().identity, draft={
        task: "retry frozen draft",
        images: [],
        mentions: [mention1],
      }),
    ),
    failed,
  )
  guard retrying.active().pending_semantic_submission is Some(pending2) else {
    fail("expected retry to start a new pending semantic submission")
  }
  assert_true(pending2.submission_id != pending1.submission_id)
  let (_, changed_again) = update(
    test_dispatch(),
    FileEditor(
      @fileeditor.SemanticSelectionChanged(owner~, reference=Some(ref2)),
    ),
    retrying,
  )
  // A stale failure from the earlier attempt must be ignored.
  let (_, ignored_stale) = update(
    test_dispatch(),
    SemanticSelectionMaterializationFailed(
      owner~,
      submission_id=pending1.submission_id,
      message="stale",
    ),
    changed_again,
  )
  assert_true(
    ignored_stale.active().pending_semantic_submission == Some(pending2),
  )
  let artifact : @mention_context.SemanticSearchArtifact = {
    path: ".openseek/semantic-sem-1.jsonl",
    pattern_count: 1,
    match_count: 1,
  }
  let (_, sent) = update(
    test_dispatch(),
    SemanticSelectionMaterialized(
      owner~,
      submission_id=pending2.submission_id,
      artifact~,
    ),
    ignored_stale,
  )
  assert_true(sent.active().pending_semantic_submission is None)
  assert_true(sent.active().run is Starting(..))
  guard sent.active().pending_prompt is Some(prompt) else {
    fail("expected materialized retry to start the turn")
  }
  assert_eq(prompt.draft, "retry frozen draft")
  assert_eq(prompt.mentions, [
    { ref_: @mention_context.SemanticSearchArtifact(artifact), range: None, },
  ])
  assert_eq(sent.active().mentions, [mention2])
}

///|
test "queued message Edit waits while semantic preparation is pending" {
  let ref1 = large_semantic_reference("sem-queued", "fn queued")
  let mention1 : Mention = {
    ref_: @mention_context.SemanticSearch(ref1),
    range: None,
  }
  let base = running_model()
  let base = base.replace_conversation({
    ..base.active(),
    queued_inputs: [{ id: "queued-1", content: "queued text", images: [], }],
  })
  let owner : @interop.ConversationKey = {
    channel: @interop.ChannelId::Local,
    session: base.active().session_id,
  }
  let (_, preparing) = update(
    test_dispatch(),
    ComposerAction(
      @composer.FollowupSubmitted(
        identity=base.composer_input().identity,
        draft={ task: "audit selection", images: [], mentions: [mention1], },
        attachments=[],
        choice=@composer.QueueNext,
      ),
    ),
    base,
  )
  guard preparing.active().pending_semantic_submission is Some(pending) else {
    fail("expected pending semantic submission on running conversation")
  }
  let (_, blocked_edit) = update(
    test_dispatch(),
    ComposerAction(
      @composer.QueuedInputEditRequested(
        identity=preparing.composer_input().identity,
        id="queued-1",
      ),
    ),
    preparing,
  )
  assert_true(blocked_edit.active().queue_edit is None)
  assert_true(
    blocked_edit.active().pending_semantic_submission == Some(pending),
  )
  // Once preparation settles, editing the queued message succeeds.
  let (_, cleared) = update(
    test_dispatch(),
    SemanticSelectionMaterializationFailed(
      owner~,
      submission_id=pending.submission_id,
      message="temporary error",
    ),
    blocked_edit,
  )
  let (_, editing) = update(
    test_dispatch(),
    ComposerAction(
      @composer.QueuedInputEditRequested(
        identity=cleared.composer_input().identity,
        id="queued-1",
      ),
    ),
    cleared,
  )
  assert_true(editing.active().queue_edit is Some(Editing(id="queued-1")))
  assert_eq(editing.active().task, "queued text")
}

///|
test "fallback PDF manual edits attach invisibly to the next prompt and recover on rejection or queue withdrawal" {
  let edit : @mention_context.PdfManualEdit = {
    pdf: "slides/deck.pdf",
    block_id: Some("title"),
    typst_sources: ["slides/deck.typ"],
    page: 1,
    original: "Old subtitle",
    updated: "New subtitle",
  }
  let base = test_model()
  let conv = { ..base.active(), pdf_manual_edits: [edit], }
  let seeded = base.replace_conversation(conv)
  let (_, submitted) = update(
    test_dispatch(),
    ComposerAction(
      @composer.DraftSubmitted(identity=seeded.composer_input().identity, draft={
        task: "Add a summary slide",
        images: [],
        mentions: [],
      }),
    ),
    seeded,
  )
  assert_eq(submitted.active().pdf_manual_edits, [])
  guard submitted.active().pending_prompt is Some(pending) else {
    fail("expected pending prompt")
  }
  assert_eq(pending.draft, "Add a summary slide")
  assert_eq(pending.pdf_manual_edits, [edit])
  let wire_prompt = @mention_context.prepend_pdf_manual_edits(
    pending.pdf_manual_edits,
    pending.draft,
  )
  assert_true(wire_prompt.has_prefix("<pdf_manual_edits>\n"))
  assert_eq(user_display_text(wire_prompt), "Add a summary slide")
  assert_eq(editable_text(wire_prompt), "Add a summary slide")

  // Rejection restores both the typed draft and the unsent PDF manual edits.
  let (_, rejected) = update_dev(
    test_dispatch(),
    StartRejected(
      session=submitted.active().session_id,
      submission_id=pending.submission_id,
      message="temporary refusal",
    ),
    submitted,
  )
  assert_eq(rejected.active().task, "Add a summary slide")
  assert_eq(rejected.active().pdf_manual_edits, [edit])

  // Deleting a queued follow-up carrying `<pdf_manual_edits>` also recovers them.
  let running_base = running_model()
  let with_queued = running_base.replace_conversation({
    ..running_base.active(),
    queued_inputs: [{ id: "q-1", content: wire_prompt, images: [], }],
  })
  let (_, deleted) = update(
    test_dispatch(),
    ComposerAction(
      @composer.QueuedInputDeleteRequested(
        identity=with_queued.composer_input().identity,
        id="q-1",
      ),
    ),
    with_queued,
  )
  assert_eq(deleted.active().pdf_manual_edits, [edit])
}
