///|
test "Cloud model content keeps the original image bytes and leaves plain text as a string" {
  let image : @composer.Image = {
    name: "picture.png",
    url: "data:image/png;base64,iVBORw0KGgo=",
  }
  let draft : @composer.Draft = {
    task: "Inspect",
    mentions: [],
    images: [image],
  }
  let content = prompt_content(draft)
  assert_true(
    content.to_json()
    is [
      { "type": "text", "text": "Inspect", .. },
      { "type": "image", "media_type": "image/png", "data": "iVBORw0KGgo=", .. },
    ],
  )
  let changed = { ..draft, images: [], }
  assert_eq(prompt_content(changed).to_json(), Json("Inspect"))
  let invalid = {
    ..draft,
    images: [{ name: "bad.png", url: "data:image/png;base64,dGV4dA==", }],
  }
  assert_true(
    try {
      ignore(prompt_content(invalid))
      false
    } catch {
      @cloud_client.RequestError(InvalidImage) => true
      _ => false
    },
  )
}

///|
test "prepared inputs cannot cross a directory replacement" {
  let state = shared_checkout_state()
  let draft : @composer.Draft = { task: "draft", mentions: [], images: [], }
  let attachments = [@protocol.AttachmentBytes(name="a", data_base64="YQ==")]
  let chat = metadata_update(
      state,
      SubmitAttachments(
        @interop.Cloud(account="fixture", session="a"),
        draft,
        attachments,
      ),
    ).conversations["a"]
  let control = controls_submit(
      controls_fixture(),
      @composer.SteerNow,
      attachments~,
    ).conversations["session"]
  let key = control.control_inputs[0].key
  let state = state.replace("a", chat).replace("b", control)
  let project = @workspace.ProjectId("project")
  let row = state.worktrees[project].rows[0]
  let version = state.workspace_version("a").unwrap()
  let reading = metadata_update(state, Open("a"))
  let missing = reading.checkout_reply(Ok([{ ..row, present: false, }]))
  let checking = metadata_update(missing, Open("b"))
  let restored = checking.checkout_reply(Ok([row]))
  assert_true(
    restored.checkout_ready("a") &&
    restored.workspace_version("a") != Some(version),
  )
  for phase in [missing, restored] {
    for
      (id, target) in [
        ("a", Turn(chat.send_request)),
        ("b", Followup("task", key)),
      ] {
      let cancelled = metadata_update(
        phase,
        InputPrepared(2, id, target, Ok(prompt_content(draft))),
      )
      let conversation = cancelled.conversations[id]
      assert_false(conversation.sending)
      assert_true(
        conversation.pending is None && conversation.control_inputs.is_empty(),
      )
      assert_eq(conversation.submission_sequence, 0)
      assert_true(cancelled.worktrees == phase.worktrees)
    }
  }
}

///|
test "first Cloud file-only submission creates once and admits the prepared file reference" {
  let emit : @cmd.Emit[Msg] = _ => @cmd.none
  let state = { ..State::empty(), user_id: Some("user"), epoch: 1, }
  let (blank, _, _) = update(state, Create, emit, token="fixture", navigation=0)
  let owner = blank.draft_identity().unwrap()
  let attachments = [
    @protocol.AttachmentBytes(name="report.pdf", data_base64="JVBERg=="),
  ]
  let draft : @composer.Draft = { task: "", images: [], mentions: [], }
  let (creating, _, _) = update(
    blank,
    SubmitAttachments(owner, draft, attachments),
    emit,
    token="fixture",
    navigation=0,
  )
  assert_true(
    creating.conversations[owner.session()].outgoing
    is Some({ input: Prompt(attachments=[_], ..), .. }),
  )
  let (created, _, selected) = update(
    creating,
    Created(1, creating.sequence, "new-session"),
    emit,
    token="fixture",
    navigation=0,
  )
  assert_true(selected is Some(SessionCreated("new-session", select=true)))
  let conversation = created.conversations["new-session"]
  assert_true(
    conversation.outgoing
    is Some({ input: Prompt(attachments=sources, ..), .. }) &&
    sources == attachments,
  )
  let stream = StreamLease::new()
  let created = metadata_update(created, WatchOpened(1, "new-session", stream))
  let created = metadata_update(
    created,
    WatchEvent(
      1,
      "new-session",
      stream,
      Snapshot({
        session_id: "new-session",
        task_id: None,
        seq: 0,
        data: {
          active_task_id: None,
          status: Idle,
          paused: false,
          queue: [],
          steers: [],
          compacting: false,
          compact_queued: false,
          questions: None,
          approval: None,
        },
      }),
    ),
  )
  let conversation = created.conversations["new-session"]
  assert_true(conversation.sending && conversation.outgoing is None)
  assert_eq(conversation.prompt_previews().map(p => p.1.task), ["report.pdf"])
  let path = ".openseek/attachments/uuid/report.pdf"
  let prepared = draft.with_mention({ ref_: File(path~), range: None, })
  let (ready, _, _) = update(
    created,
    InputPrepared(
      1,
      "new-session",
      Turn(conversation.request),
      Ok(prompt_content(prepared)),
    ),
    emit,
    token="fixture",
    navigation=0,
  )
  assert_true(ready.conversations["new-session"].initial_attachments.is_empty())
  assert_eq(
    ready.conversations["new-session"].pending.unwrap().content.text(),
    prepared.prompt(),
  )
  let (admitted, _, _) = update(
    ready,
    StreamEvent(1, "new-session", conversation.request, {
      session_id: "new-session",
      task_id: "task",
      seq: 1,
      kind: "task_started",
      data: {},
    }),
    emit,
    token="fixture",
    navigation=0,
  )
  assert_true(admitted.conversations["new-session"].pending is None)
  assert_eq(
    admitted.conversations["new-session"].prompt_previews().map(p => p.1.task),
    ["report.pdf"],
  )
  assert_true(admitted.conversations["new-session"].initial_submission is None)
}

///|
test "a task started by another client cannot acknowledge an uploading prompt" {
  let draft : @composer.Draft = { task: "local", images: [], mentions: [], }
  let source = @protocol.AttachmentBytes(name="a", data_base64="YQ==")
  let uploading = metadata_update(
    shared_checkout_state(),
    SubmitAttachments(@interop.Cloud(account="fixture", session="a"), draft, [
      source,
    ]),
  )
  let chat = uploading.conversations["a"]
  let other = metadata_update(
    uploading,
    StreamEvent(2, "a", chat.request, {
      session_id: "a",
      task_id: "remote",
      seq: chat.last_seq.unwrap_or(0) + 1,
      kind: "task_started",
      data: {},
    }),
  )
  assert_true(other.conversations["a"].pending is None)
  assert_eq(other.conversations["a"].submission_sequence, 0)
  let restored = metadata_update(
      other,
      InputPrepared(2, "a", Turn(chat.send_request), Ok(prompt_content(draft))),
    ).conversations["a"]
  assert_true(restored.pending is None && !restored.sending)
  assert_eq(restored.submission_sequence, 0)
  assert_true(restored.admitted_prompts.is_empty())
}

///|
test "reopening during upload waits for the same checkout before handing off once" {
  let state = shared_checkout_state()
  let draft : @composer.Draft = { task: "keep", mentions: [], images: [], }
  let source = @protocol.AttachmentBytes(name="a", data_base64="YQ==")
  let sending = metadata_update(
    state,
    SubmitAttachments(@interop.Cloud(account="fixture", session="a"), draft, [
      source,
    ]),
  )
  let checking = metadata_update(sending, Open("a"))
  let completed = InputPrepared(
    2,
    "a",
    Turn(sending.conversations["a"].send_request),
    Ok(prompt_content(draft)),
  )
  let paused = metadata_update(checking, completed)
  assert_true(
    paused.conversations["a"].pending is Some({ phase: Prepared(_), .. }),
  )
  let project = @workspace.ProjectId("project")
  let ready = paused.checkout_reply(
    Ok(state.worktrees[project].rows),
    request=checking.sequence,
  )
  assert_true(
    ready.conversations["a"].pending is Some({ phase: Dispatched, .. }),
  )
  assert_true(metadata_update(ready, completed) == ready)
}
