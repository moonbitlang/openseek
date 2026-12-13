///|
test "Cloud prepares file mentions in the same command before and after creation" {
  let model = integrated_cloud_model()
  let draft : @composer.Draft = {
    task: "",
    mentions: [{ ref_: File(path="index.html"), range: None, }],
    images: [],
  }
  let (_, sending) = update(
    test_dispatch(),
    ComposerAction(
      @composer.DraftSubmitted(identity=model.composer_input().identity, draft~),
    ),
    model,
  )
  assert_eq(
    sending.cloud.conversations["cloud-a"].pending.unwrap().content.text(),
    draft.prompt(),
  )
  let (_, blank) = update(test_dispatch(), CloudAction(@cloud.Create), model)
  let (_, creating) = update(
    test_dispatch(),
    ComposerAction(
      @composer.DraftSubmitted(identity=blank.composer_input().identity, draft~),
    ),
    blank,
  )
  let (_, created) = update(
    test_dispatch(),
    CloudAction(
      @cloud.Created(creating.cloud.epoch, creating.cloud.sequence, "new-cloud"),
    ),
    creating,
  )
  let submission = created.cloud.conversations["new-cloud"].outgoing.unwrap()
  assert_true(
    submission.input is @cloud.Prompt(content~, draft=source, ..) &&
    source == draft &&
    content.text() == draft.prompt(),
  )
}

///|
test "Cloud file chips and transcript links open session source previews" {
  let model = integrated_cloud_model()
  let identity = model.composer_input().identity
  let mention : @composer.Mention = {
    ref_: File(path="index.html"),
    range: None,
  }
  let actions = [
    ComposerAction(@composer.MentionOpened(identity~, mention~)),
    TranscriptLinkOpened(
      slot=model.transcript_slot().unwrap().key(),
      path="index.html",
    ),
    TranscriptLocationOpened(
      slot=model.transcript_slot().unwrap().key(),
      @mention_context.target(Symbol(name="heading", file="index.html", line=3)).unwrap(),
    ),
  ]
  let expected = @resource.join_relative(
    file_ctx(model).root().unwrap(),
    Relative("index.html"),
  )
  for action in actions {
    let (_, opened) = update(test_dispatch(), action, model)
    assert_eq(@dock.active_file(opened.dock_state()), Some(expected))
    assert_true(opened.right_panel_open)
    assert_eq(opened.file_panel.owner, Some(identity.owner))
    assert_true(opened.file_panel.docs.contains(expected))
  }
  for
    owner in [
      @interop.Cloud(account="other-account", session="cloud-a"),
      @interop.Cloud(account="fixture-user", session="other-session"),
    ] {
    let (_, ignored) = update(
      test_dispatch(),
      ComposerAction(
        @composer.MentionOpened(identity={ ..identity, owner, }, mention~),
      ),
      model,
    )
    assert_true(ignored.docks == model.docks)
  }
  for
    path in [
      "/tmp/index.html",
      "../index.html",
      "file:///tmp/index.html",
      expected.to_string(),
    ] {
    let (_, ignored) = update(test_dispatch(), OpenFile(path), model)
    assert_true(ignored.docks == model.docks)
  }
}

///|
test "Cloud editor feedback uses the current resource identity and Annotation contract" {
  let model = integrated_cloud_model()
  let path = @resource.join_relative(
    file_ctx(model).root().unwrap(),
    Relative("src/main.mbt"),
  )
  let range = @common.Range(2, 1, 3, 4)
  let event = (resource : @common.Uri) => {
    FileEditor(
      @fileeditor.EditorCommentAdded(
        resource=@fileeditor.ModelUri::of(resource),
        file=Relative("src/main.mbt"),
        range~,
        quote="exact selection",
        comment="Explain this",
        feedback_id="feedback",
      ),
    )
  }
  let reply = model.routed_editor_feedback(event(path)).unwrap()
  assert_eq(reply.identity, model.composer_input().identity)
  assert_false(reply.send)
  guard reply.content is @composer.Annotation(mention) else {
    fail("missing annotation")
  }
  let draft : @composer.Draft = {
    task: "Existing draft",
    mentions: [mention],
    images: [],
  }
  let (_, sending) = update(
    test_dispatch(),
    ComposerAction(@composer.DraftSubmitted(identity=reply.identity, draft~)),
    model,
  )
  assert_eq(
    sending.cloud.conversations["cloud-a"].pending.unwrap().content.text(),
    draft.prompt(),
  )
  assert_true(draft.prompt().contains("<annotation"))
  assert_true(draft.prompt().contains("exact selection"))
  let (_, opened) = update(
    test_dispatch(),
    ComposerAction(@composer.MentionOpened(identity=reply.identity, mention~)),
    model,
  )
  assert_eq(@dock.active_file(opened.dock_state()), Some(path))
  assert_true(opened.file_panel.docs.contains(path))
  assert_true(
    model
    .routed_editor_feedback(
      FileEditor(
        @fileeditor.ApplyEditorFeedback(@fileeditor.ModelUri::of(path)),
      ),
    )
    .unwrap().send,
  )
  for (account, session) in [("other", "cloud-a"), ("fixture-user", "other")] {
    let foreign = @resource.join_relative(
      @resource.cloud_root(@cloud.cloud_origin, account, session).unwrap(),
      Relative("src/main.mbt"),
    )
    assert_true(model.routed_editor_feedback(event(foreign)) is None)
    let (_, ignored) = update(test_dispatch(), event(foreign), model)
    assert_true(ignored.active_conversation() == model.active_conversation())
  }
  let archived = {
    ..model,
    cloud: {
      ..model.cloud,
      sessions: model.cloud.sessions.map(session => {
        ..session,
        archived: true,
      }),
    },
  }
  assert_false(file_ctx(archived).feedback_enabled)
  assert_true(archived.routed_editor_feedback(event(path)) is None)
  let conversation = model.cloud.conversations["cloud-a"]
  let conversations = model.cloud.conversations.copy()
  conversations["cloud-a"] = { ..conversation, generating: true, }
  let running = { ..model, cloud: { ..model.cloud, conversations, }, }
  assert_true(running.routed_editor_feedback(event(path)) is Some(_))
  let (_, unchanged) = update(
    test_dispatch(),
    ComposerAction(@composer.DraftSubmitted(identity=reply.identity, draft~)),
    running,
  )
  assert_true(unchanged.cloud.conversations["cloud-a"].pending is None)
}

///|
fn Model::routed_editor_feedback(
  self : Model,
  message : Msg,
) -> @composer.QuoteReply? {
  let replies : Array[@composer.QuoteReply] = []
  ignore(
    update(
      @cmd.Emit(message => {
        if message is ComposerReply(reply) {
          replies.push(reply)
        }
        @cmd.none
      }),
      message,
      self,
    ),
  )
  replies.get(0)
}

///|
test "Cloud file menu downloads an unopened target without changing the active preview" {
  let model = integrated_cloud_model()
  let root = file_ctx(model).root().unwrap()
  let target = @resource.join_relative(root, Relative("src/data.bin"))
  let (_, pending) = update(
    test_dispatch(),
    DownloadFile("src/data.bin"),
    model,
  )
  assert_eq(pending.file_panel.download, Some(target))
  assert_true(pending.dock_state() == model.dock_state())
  assert_false(pending.file_panel.docs.contains(target))
  let (_, duplicate) = update(
    test_dispatch(),
    DownloadFile("other.bin"),
    pending,
  )
  assert_eq(duplicate.file_panel.download, Some(target))
  assert_eq(
    duplicate.file_panel.download_generation,
    pending.file_panel.download_generation,
  )
  let foreign = @resource.cloud_root(
    @cloud.cloud_origin, "other-account", "cloud-a",
  ).unwrap()
  for
    path in [
      "../outside.bin",
      "/outside.bin",
      @resource.join_relative(foreign, Relative("data.bin")).to_string(),
    ] {
    let (_, ignored) = update(test_dispatch(), DownloadFile(path), model)
    assert_true(ignored.file_panel.download is None)
    let (_, ignored) = update(test_dispatch(), ShareFile(path), model)
    assert_false(ignored.file_share_dialog.is_open())
  }
}

///|
test "file sharing resolves relative and absolute paths only inside the owning checkout" {
  let model = test_model()
  let expected = model.test_file("src/data.bin")
  for path in ["src/data.bin", expected.path, expected.to_string()] {
    assert_eq(model.workspace_file(path), Some(expected))
  }
  for
    path in ["../data.bin", "/other/data.bin", "https://example.test/data.bin"] {
    assert_true(model.workspace_file(path) is None)
  }
}

///|
test "session file cards resolve menu actions against the same durable project path as Open" {
  let model = test_model()
  let path = "scratch/artifact/page.html"
  let project = model.active().project()
  let expected = @resource.join_relative(
    project,
    Relative(".openseek/sessions/desktop-test/scratch/artifact/page.html"),
  )
  assert_eq(model.workspace_file(path), Some(expected))
  assert_eq(
    model.session_file_target(path),
    Some(
      (project, ".openseek/sessions/desktop-test/scratch/artifact/page.html"),
    ),
  )
  assert_true(model.workspace_file("scratch/artifact/../other.html") is None)
}

///|
test "Cloud interactive follow-ups submit with preserved draft and close when archived or expired" {
  let model = integrated_cloud_model()
  let slot = model.transcript_slot().unwrap().key()
  let snapshot = @mention_context.artifact_snapshot(
    "scratch/artifact/speedup-v1.html", "{\"title\":\"Parallel speedup · 50% sequential\",\"state\":{\"serial_percent\":50,\"workers\":8}}",
  ).unwrap()
  // Live Cloud transcript and unsent Cloud draft project distinct inputs.
  let live_input = model.transcript_input()
  assert_false(model.cloud_archived())
  let (_, draft_model) = update(
    test_dispatch(),
    CloudAction(@cloud.Create),
    model,
  )
  assert_true(draft_model.cloud_draft_identity() is Some(_))
  assert_true(live_input != draft_model.transcript_input())

  // Idle Cloud conversation accepts ArtifactFollowupRequested and sends with preserved draft.
  let user_draft : @composer.Draft = {
    task: "Keep my draft",
    mentions: [],
    images: [],
  }
  let conv = model.cloud.conversations["cloud-a"]
  let with_draft = {
    ..model,
    cloud: model.cloud.replace("cloud-a", {
      ..conv,
      initial_submission: Some(user_draft),
    }),
  }
  let (_, opened) = update(
    test_dispatch(),
    ArtifactFollowupRequested(
      slot~,
      prompt="Why is it 1.78x?",
      title="Explain this speedup",
      snapshot=Some(snapshot),
    ),
    with_draft,
  )
  assert_true(opened.artifact_followup is Some(_))
  let (_, sent) = update(test_dispatch(), ArtifactFollowupConfirmed, opened)
  assert_true(sent.artifact_followup is None)
  let sent_conv = sent.cloud.conversations["cloud-a"]
  assert_true(
    sent_conv.pending
    is Some({ preserve_draft: true, result_id: None, content, .. }) &&
    content.text().contains("Why is it 1.78x?") &&
    content.text().contains("<interactive_answer>"),
  )
  assert_eq(sent_conv.initial_submission, Some(user_draft))

  // Archiving a Cloud conversation dismisses an open follow-up dialog and blocks new requests.
  let archived_open = {
    ..opened,
    cloud: {
      ..opened.cloud,
      sessions: opened.cloud.sessions.map(session => {
        ..session,
        archived: true,
      }),
    },
  }
  let (_, reconciled) = update(test_dispatch(), CloseSelectMenu, archived_open)
  assert_true(reconciled.artifact_followup is None)
  let (_, ignored) = update(
    test_dispatch(),
    ArtifactFollowupRequested(
      slot~,
      prompt="Should not open",
      title="Archived",
      snapshot=Some(snapshot),
    ),
    reconciled,
  )
  assert_true(ignored.artifact_followup is None)

  // CloudArtifactExpired expires only the matching access token+epoch.
  let current_access = model.cloud_skills_access().unwrap()
  let stale_access : @cloud_client.Access = {
    token: "stale-token",
    epoch: current_access.epoch,
  }
  let (_, kept) = update(
    test_dispatch(),
    CloudArtifactExpired(stale_access),
    model,
  )
  assert_true(kept.account is Some(_))
  let (_, expired) = update(
    test_dispatch(),
    CloudArtifactExpired(current_access),
    model,
  )
  assert_true(expired.account is None)
}
