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
  let project = model.active().store()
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

  // Archiving a Cloud conversation via real Edit/Edited dismisses an open follow-up dialog and blocks new requests.
  let (_, archiving) = update(
    test_dispatch(),
    CloudAction(
      @cloud.Edit(account="fixture-user", session="cloud-a", edit=Archive(true)),
    ),
    opened,
  )
  let archive_request = archiving.cloud.metadata_saves["cloud-a"].request
  let (_, archived) = update(
    test_dispatch(),
    CloudAction(
      @cloud.Edited(archiving.cloud.epoch, "cloud-a", archive_request),
    ),
    archiving,
  )
  assert_true(archived.cloud.is_archived("cloud-a"))
  assert_true(archived.artifact_followup is None)
  let (_, reopened_archived) = update(
    test_dispatch(),
    OpenCloudConversation(account="fixture-user", session="cloud-a"),
    archived,
  )
  assert_true(reopened_archived.cloud_archived())
  let archived_slot = reopened_archived.transcript_slot().unwrap().key()
  let (_, ignored) = update(
    test_dispatch(),
    ArtifactFollowupRequested(
      slot=archived_slot,
      prompt="Should not open",
      title="Archived",
      snapshot=Some(snapshot),
    ),
    reopened_archived,
  )
  assert_true(ignored.artifact_followup is None)

  // Unrelated session retirement advances composer_entry_changes without breaking an open follow-up dialog.
  let second_session : @cloud.Session = {
    ..opened.cloud.sessions[0],
    id: "cloud-b",
    title: Some("Other Cloud session"),
  }
  let with_two_sessions = {
    ..opened,
    cloud: {
      ..opened.cloud,
      sessions: [opened.cloud.sessions[0], second_session],
    },
  }
  let (_, deleting_b) = update(
    test_dispatch(),
    CloudAction(@cloud.Delete("cloud-b")),
    with_two_sessions,
  )
  let delete_b_request = deleting_b.cloud.deletions["cloud-b"]
  let (_, after_other_deleted) = update(
    test_dispatch(),
    CloudAction(
      @cloud.Deleted(deleting_b.cloud.epoch, "cloud-b", delete_b_request),
    ),
    deleting_b,
  )
  assert_true(after_other_deleted.composer_entry_changes.length() > 0)
  assert_true(
    after_other_deleted.artifact_followup is Some(followup) &&
    after_other_deleted.artifact_followup_matches(followup) is Some(_),
  )
  let (_, confirmed_after_unrelated_retire) = update(
    test_dispatch(),
    ArtifactFollowupConfirmed,
    after_other_deleted,
  )
  assert_true(confirmed_after_unrelated_retire.artifact_followup is None)
  assert_true(
    confirmed_after_unrelated_retire.cloud.conversations["cloud-a"].pending
    is Some({ preserve_draft: true, .. }),
  )

  // Account sign-out / change immediately dismisses an open Cloud follow-up dialog.
  let (_, signed_out) = update(
    test_dispatch(),
    AccountLoaded(opened.account_epoch, Ok(None)),
    opened,
  )
  assert_true(signed_out.account is None)
  assert_true(signed_out.artifact_followup is None)

  // CloudArtifactExpired expires only the matching access token+epoch.
  let current_access = model.cloud_skills_access().unwrap()
  let stale_token_access : @cloud_client.Access = {
    token: "stale-token",
    epoch: current_access.epoch,
  }
  let stale_epoch_access : @cloud_client.Access = {
    token: current_access.token,
    epoch: current_access.epoch - 1,
  }
  for stale in [stale_token_access, stale_epoch_access] {
    let (_, kept) = update(test_dispatch(), CloudArtifactExpired(stale), model)
    assert_true(kept.account is Some(_))
  }
  let (_, expired) = update(
    test_dispatch(),
    CloudArtifactExpired(current_access),
    model,
  )
  assert_true(expired.account is None)

  // transcript_input() omits cloud_access when account user_id mismatches cloud.user_id.
  let mismatched_account = {
    ..model,
    account: Some({
      token: "ts_other",
      user: { user_id: "other-user", login: "other", avatar_url: "", },
    }),
  }
  let without_account = { ..model, account: None, }
  assert_true(
    mismatched_account.transcript_input() == without_account.transcript_input(),
  )
  assert_true(mismatched_account.transcript_input() != model.transcript_input())

  // Session artifact paths resolve under openseek-cloud-artifact:// and keep workspace paths distinct.
  let artifact_root = @resource.cloud_artifact_root(
    @cloud.cloud_origin, "fixture-user", "cloud-a",
  ).unwrap()
  let expected_artifact = @resource.join_relative(
    artifact_root,
    Relative("page.html"),
  )
  assert_eq(
    model.workspace_file("scratch\\artifact\\page.html"),
    Some(expected_artifact),
  )
  assert_eq(
    model.workspace_file(expected_artifact.to_string()),
    Some(expected_artifact),
  )
  let (_, opened_file) = update(
    test_dispatch(),
    OpenFile("scratch\\artifact\\page.html"),
    model,
  )
  assert_eq(
    @dock.active_file(opened_file.dock_state()),
    Some(expected_artifact),
  )
  // Cloud artifact downloads and shares accept both markdown paths and artifact URIs.
  let (_, downloading) = update(
    test_dispatch(),
    DownloadFile("scratch/artifact/page.html"),
    model,
  )
  assert_eq(downloading.file_panel.download, Some(expected_artifact))
  let (_, sharing) = update(
    test_dispatch(),
    ShareFile(expected_artifact.to_string()),
    model,
  )
  assert_true(sharing.file_share_dialog.is_open())
  // Workspace HTML preview does not apply to Cloud session artifacts.
  let workspace_root = file_ctx(model).root().unwrap()
  assert_true(@resource.relative_to(expected_artifact, workspace_root) is None)
  let expected_workspace = @resource.join_relative(
    workspace_root,
    Relative("reports/page.html"),
  )
  assert_eq(
    @resource.relative_to(expected_workspace, workspace_root),
    Some(@pathx.Relative("reports/page.html")),
  )
  assert_eq(
    model.workspace_file("reports\\page.html"),
    Some(expected_workspace),
  )
}

///|
test "Host FollowupQueue rejects artifact follow-ups while cancelling or unready" {
  let running = running_model().with_host_endpoint(
    followup_behavior=FollowupQueue,
  )
  let slot = running.transcript_slot().unwrap().key()
  // Ready running Host turn in FollowupQueue mode accepts artifact follow-ups.
  assert_true(
    running.composer_input().presentation.primary_action
    is @composer.Running(
      steer_available=true,
      queue_available=true,
      submit=Queue,
      ..
    ),
  )
  let (_, opened) = update(
    test_dispatch(),
    ArtifactFollowupRequested(
      slot~,
      prompt="Queue on Host",
      title="Host Queue",
      snapshot=None,
    ),
    running,
  )
  assert_true(opened.artifact_followup is Some(_))
  // Transitioning the running Host turn to Cancelling makes steer_available=false
  // while queue_available remains true; artifact_followup_target must reject it.
  let cancelling = opened.replace_conversation({
    ..opened.active_conversation().unwrap(),
    run: Open(run_id="run-1", stage=Cancelling),
  })
  assert_true(
    cancelling.composer_input().presentation.primary_action
    is @composer.Running(
      steer_available=false,
      queue_available=true,
      submit=Queue,
      ..
    ),
  )
  assert_true(cancelling.artifact_followup_target(slot) is None)
  let (_, dismissed_on_confirm) = update(
    test_dispatch(),
    ArtifactFollowupConfirmed,
    cancelling,
  )
  assert_true(dismissed_on_confirm.artifact_followup is None)
  assert_true(
    dismissed_on_confirm.active_conversation().unwrap().queued_inputs.is_empty(),
  )
  let (_, rejected_new) = update(
    test_dispatch(),
    ArtifactFollowupRequested(
      slot~,
      prompt="Should not open while cancelling",
      title="Blocked",
      snapshot=None,
    ),
    dismissed_on_confirm,
  )
  assert_true(rejected_new.artifact_followup is None)
}

///|
test "Cloud synchronous file opens suppress duplicate panel reconciliation reads while Host stays async" {
  let cloud = integrated_cloud_model()
  let host = test_model()
  let identity = cloud.composer_input().identity
  let slot = cloud.transcript_slot().unwrap().key()
  let workspace_root = file_ctx(cloud).root().unwrap()
  let workspace_uri = @resource.join_relative(
    workspace_root,
    Relative("scratch/artifact/demo.html"),
  )
  let range = @common.Range(1, 1, 1, 5)
  let cloud_open_msgs : Array[Msg] = [
    OpenFile("scratch/artifact/demo.html"),
    OpenWorkspaceFile(workspace_uri.to_string()),
    TranscriptLinkOpened(slot~, path="scratch/artifact/demo.html"),
    TranscriptLocationOpened(
      slot~,
      @mention_context.target(
        Symbol(name="chart", file="scratch/artifact/demo.html", line=1),
      ).unwrap(),
    ),
    ComposerAction(
      @composer.MentionOpened(identity~, mention={
        ref_: File(path="scratch/artifact/demo.html"),
        range: None,
      }),
    ),
    FileEditor(
      @fileeditor.SearchMatchSelected(path="scratch/artifact/demo.html", range~),
    ),
    FileEditor(
      @fileeditor.FileSelected(
        path=Relative("scratch/artifact/demo.html"),
        name="demo.html",
      ),
    ),
    FileEditor(
      @fileeditor.OpenNavigationLocation(
        owner=identity.owner,
        path=workspace_uri,
        range~,
        cloud_epoch=Some(file_ctx(cloud).cloud_files.unwrap().epoch),
      ),
    ),
  ]
  for msg in cloud_open_msgs {
    let (_, opened) = update(test_dispatch(), msg, cloud)
    assert_true(opened.opened_editor_since(cloud))
    assert_true(opened.right_panel_open)
    assert_true(@dock.active_file(opened.dock_state()) is Some(_))
  }

  // The same link only opens a file while its owner's child transcript exists.
  let subagent_link = CloudSubagentLink("scratch/artifact/demo.html")
  let (_, ignored) = update(test_dispatch(), subagent_link, cloud)
  assert_false(ignored.opened_editor_since(cloud))
  let (_, child) = open_cloud_subagent(test_dispatch(), cloud, "cloud-a-sr-1")
  let (_, linked) = update(test_dispatch(), subagent_link, child)
  assert_true(linked.opened_editor_since(child))

  // ToggleRightPanel (closed -> open) with an active file tab in TabReadFailed must
  // still run panel_toggle_cmds(opening=true) and retry loading on both Cloud and Host.
  let (_, cloud_opened) = update(
    test_dispatch(),
    OpenWorkspaceFile(workspace_uri.to_string()),
    cloud,
  )
  let cloud_failed_docs = cloud_opened.file_panel.docs.copy()
  cloud_failed_docs[workspace_uri] = {
    ..cloud_failed_docs[workspace_uri],
    state: TabReadFailed(@fileeditor.Cloud(Unreachable)),
    stale: true,
  }
  let (_, cloud_closed) = update(test_dispatch(), ToggleRightPanel, {
    ..cloud_opened,
    file_panel: { ..cloud_opened.file_panel, docs: cloud_failed_docs, },
  })
  assert_false(cloud_closed.right_panel_open)
  assert_true(
    cloud_closed.file_panel.docs[workspace_uri].state is TabReadFailed(_),
  )
  let (_, cloud_reopened) = update(
    test_dispatch(),
    ToggleRightPanel,
    cloud_closed,
  )
  assert_true(cloud_reopened.right_panel_open)
  assert_false(cloud_reopened.opened_editor_since(cloud_closed))
  assert_true(cloud_reopened.file_panel.docs[workspace_uri].state is TabLoading)
  assert_false(cloud_reopened.file_panel.docs[workspace_uri].stale)

  let (_, host_pending) = update(
    test_dispatch(),
    OpenFile("src/main.mbt"),
    host,
  )
  let host_opened = host_pending.test_resolve_editor("src/main.mbt")
  let host_file = host.test_file("src/main.mbt")
  let host_failed_docs = host_opened.file_panel.docs.copy()
  host_failed_docs[host_file] = {
    ..host_failed_docs[host_file],
    state: TabReadFailed(@fileeditor.Cloud(Unreachable)),
    stale: true,
  }
  let (_, host_closed) = update(test_dispatch(), ToggleRightPanel, {
    ..host_opened,
    file_panel: { ..host_opened.file_panel, docs: host_failed_docs, },
  })
  assert_false(host_closed.right_panel_open)
  assert_true(host_closed.file_panel.docs[host_file].state is TabReadFailed(_))
  let (_, host_reopened) = update(
    test_dispatch(),
    ToggleRightPanel,
    host_closed,
  )
  assert_true(host_reopened.right_panel_open)
  assert_false(host_reopened.opened_editor_since(host_closed))
  assert_true(host_reopened.file_panel.docs[host_file].state is TabLoading)
  assert_false(host_reopened.file_panel.docs[host_file].stale)
}

///|
test "Cloud workspace surfaces keep scratch/artifact paths in workspace while Markdown links open session artifacts" {
  let model = integrated_cloud_model()
  let identity = model.composer_input().identity
  let workspace_root = file_ctx(model).root().unwrap()
  let artifact_root = @resource.cloud_artifact_root(
    @cloud.cloud_origin, "fixture-user", "cloud-a",
  ).unwrap()
  let expected_workspace = @resource.join_relative(
    workspace_root,
    Relative("scratch/artifact/demo.html"),
  )
  let expected_artifact = @resource.join_relative(
    artifact_root,
    Relative("demo.html"),
  )
  let range = @common.Range(2, 1, 2, 10)
  let slot = model.transcript_slot().unwrap().key()

  // SearchMatchSelected, MentionOpened, TranscriptLocationOpened (sent chips),
  // and OpenWorkspaceFile strictly target workspace/.
  let workspace_msgs : Array[Msg] = [
    FileEditor(
      @fileeditor.SearchMatchSelected(path="scratch/artifact/demo.html", range~),
    ),
    ComposerAction(
      @composer.MentionOpened(identity~, mention={
        ref_: File(path="scratch/artifact/demo.html"),
        range: None,
      }),
    ),
    TranscriptLocationOpened(
      slot~,
      @mention_context.target(
        Annotation(
          file="scratch/artifact/demo.html",
          start_line=2,
          end_line=2,
          quote="demo",
          comment="Inspect workspace copy",
          side=WorkingRevision,
        ),
      ).unwrap(),
    ),
    OpenWorkspaceFile(expected_workspace.to_string()),
  ]
  for msg in workspace_msgs {
    let (_, opened) = update(test_dispatch(), msg, model)
    assert_eq(@dock.active_file(opened.dock_state()), Some(expected_workspace))
    assert_true(opened.right_panel_open)
    assert_true(opened.file_panel.docs.contains(expected_workspace))
    assert_false(opened.file_panel.docs.contains(expected_artifact))
  }

  // Markdown OpenFile routes canonical `artifact/<name>` and legacy `scratch/artifact/` references to session artifacts.
  for
    markdown_path in [
      "artifact/demo.html", "./artifact/./demo.html", "artifact\\demo.html", "scratch/artifact/demo.html",
      "./scratch/artifact/./demo.html", "scratch\\artifact\\demo.html",
    ] {
    let (_, opened) = update(test_dispatch(), OpenFile(markdown_path), model)
    assert_eq(@dock.active_file(opened.dock_state()), Some(expected_artifact))
    assert_true(opened.file_panel.docs.contains(expected_artifact))
    assert_false(opened.file_panel.docs.contains(expected_workspace))
  }

  // Non-HTML canonical session deliverables (`artifact/<name>`) also route to the artifact store,
  // while nested `artifact/sub/demo.html` stays in the workspace.
  let expected_deck = @resource.join_relative(
    artifact_root,
    Relative("deck-v1.pptx"),
  )
  let (_, opened_deck) = update(
    test_dispatch(),
    OpenFile("artifact/deck-v1.pptx"),
    model,
  )
  assert_eq(@dock.active_file(opened_deck.dock_state()), Some(expected_deck))
  let expected_nested_ws = @resource.join_relative(
    workspace_root,
    Relative("artifact/sub/demo.html"),
  )
  let (_, opened_nested) = update(
    test_dispatch(),
    OpenFile("artifact/sub/demo.html"),
    model,
  )
  assert_eq(
    @dock.active_file(opened_nested.dock_state()),
    Some(expected_nested_ws),
  )

  // OpenFile still rejects explicit URIs, and OpenWorkspaceFile rejects foreign or artifact URIs.
  let foreign_root = @resource.cloud_root(
    @cloud.cloud_origin, "other-account", "cloud-a",
  ).unwrap()
  let foreign_uri = @resource.join_relative(
    foreign_root,
    Relative("scratch/artifact/demo.html"),
  )
  let (_, ignored_open) = update(
    test_dispatch(),
    OpenFile(expected_workspace.to_string()),
    model,
  )
  assert_true(ignored_open.docks == model.docks)
  for
    rejected_uri in [
      foreign_uri.to_string(),
      expected_artifact.to_string(),
      workspace_root.to_string(),
    ] {
    let (_, ignored) = update(
      test_dispatch(),
      OpenWorkspaceFile(rejected_uri),
      model,
    )
    assert_true(ignored.docks == model.docks)
  }
}

///|
test "split_editor_position_suffix isolates line and column suffixes before artifact lookup" {
  assert_eq(
    split_editor_position_suffix("artifact/demo.html:12"),
    ("artifact/demo.html", ":12"),
  )
  assert_eq(
    split_editor_position_suffix("artifact/demo.html:12:4"),
    ("artifact/demo.html", ":12:4"),
  )
  assert_eq(
    split_editor_position_suffix("artifact/demo.html#L15"),
    ("artifact/demo.html", "#L15"),
  )
  assert_eq(
    split_editor_position_suffix("artifact/demo.html"),
    ("artifact/demo.html", ""),
  )
  assert_eq(
    split_editor_position_suffix("artifact/demo.html:0"),
    ("artifact/demo.html:0", ""),
  )
  assert_eq(
    split_editor_position_suffix("artifact/demo.html#L0"),
    ("artifact/demo.html#L0", ""),
  )
}

///|
test "Local worktree supports session artifact Share/Preview URIs and isolates OpenWorkspaceFile" {
  let project_uri = @interop.ChannelId::Local.test_resource("/work/project")
  let worktree_uri = @interop.ChannelId::Local.test_resource(
    "/work/project/.worktrees/wt-art",
  )
  let conv = test_conversation()
  let model = {
    ..test_model()
    .replace_conversation({
      ..conv,
      checkout: worktree_checkout(project_uri, "wt-art"),
    })
    .with_dev(dev => {
      dev
      .with_workspaces([project_uri])
      .with_worktrees(
        project_uri,
        [
          {
            name: "wt-art",
            sessions: [conv.session_id],
            path: Some(worktree_uri),
            present: true,
          },
        ],
        generation=1,
      )
    }),
    is_desktop: true,
    account: Some({
      token: "ts_local",
      user: { user_id: "local-user", login: "local", avatar_url: "", },
    }),
  }
  let session_artifact_uri = @resource.join_relative(
    project_uri,
    Relative(
      ".openseek/sessions/\{conv.session_id}/artifacts/dashboard-v1.html",
    ),
  )
  let legacy_artifact_uri = @resource.join_relative(
    project_uri,
    Relative(
      ".openseek/sessions/\{conv.session_id}/scratch/artifact/sub/view.html",
    ),
  )
  let sibling_artifact_uri = @resource.join_relative(
    project_uri,
    Relative(".openseek/sessions/other-session/artifacts/dashboard-v1.html"),
  )
  let workspace_artifact_uri = @resource.join_relative(
    worktree_uri,
    Relative("artifact/dashboard-v1.html"),
  )
  assert_eq(
    model.host_session_artifact_root(session_artifact_uri),
    Some(project_uri),
  )
  assert_eq(
    model.host_session_artifact_root(legacy_artifact_uri),
    Some(project_uri),
  )
  assert_eq(model.host_session_artifact_root(sibling_artifact_uri), None)
  assert_eq(model.host_session_artifact_root(workspace_artifact_uri), None)
  // workspace_file accepts both transcript relative path and open worktree editor URI.
  assert_eq(
    model.workspace_file("artifact/dashboard-v1.html"),
    Some(session_artifact_uri),
  )
  assert_eq(
    model.workspace_file(session_artifact_uri.to_string()),
    Some(session_artifact_uri),
  )
  // ShareFile opens dialog for both transcript path and worktree editor artifact URI.
  let (_, share_from_card) = update(
    test_dispatch(),
    ShareFile("artifact/dashboard-v1.html"),
    model,
  )
  assert_true(share_from_card.file_share_dialog.is_open())
  let (_, share_from_uri) = update(
    test_dispatch(),
    ShareFile(session_artifact_uri.to_string()),
    model,
  )
  assert_true(share_from_uri.file_share_dialog.is_open())
  // PreviewFile opens a browser tab for both transcript artifact and open editor artifact URI.
  let (_, preview_from_card) = update(
    test_dispatch(),
    PreviewFile("artifact/dashboard-v1.html"),
    model,
  )
  assert_true(preview_from_card.right_panel_open)
  assert_true(
    preview_from_card.dock_state().active is Some(@dock.DockTab::Browser(..)),
  )
  let (_, preview_from_uri) = update(
    test_dispatch(),
    PreviewFile(session_artifact_uri.to_string()),
    model,
  )
  assert_true(preview_from_uri.right_panel_open)
  assert_true(
    preview_from_uri.dock_state().active is Some(@dock.DockTab::Browser(..)),
  )
  // OpenWorkspaceFile accepts openseek:// URIs under the worktree checkout and rejects foreign URIs.
  let gen_before = model.file_panel.file_link_generation
  let (_, opened_ws) = update(
    test_dispatch(),
    OpenWorkspaceFile(workspace_artifact_uri.to_string()),
    model,
  )
  assert_eq(opened_ws.file_panel.file_link_generation, gen_before + 1)
  let (_, rejected_ws) = update(
    test_dispatch(),
    OpenWorkspaceFile(sibling_artifact_uri.to_string()),
    model,
  )
  assert_eq(rejected_ws.file_panel.file_link_generation, gen_before)
}

///|
test "Cloud OpenFile strips :line[:col] and #Lline suffixes for both session artifacts and workspace files" {
  let model = integrated_cloud_model()
  let artifact_root = @resource.cloud_artifact_root(
    @cloud.cloud_origin, "fixture-user", "cloud-a",
  ).unwrap()
  let ws_root = file_ctx(model).root().unwrap()
  let (_, after_flat) = update(
    test_dispatch(),
    OpenFile("artifact/foo.html:10:2"),
    model,
  )
  assert_eq(
    @dock.active_file(after_flat.dock_state()),
    Some(@resource.join_relative(artifact_root, Relative("foo.html"))),
  )
  let (_, after_legacy) = update(
    test_dispatch(),
    OpenFile("scratch/artifact/bar.html#L5"),
    model,
  )
  assert_eq(
    @dock.active_file(after_legacy.dock_state()),
    Some(@resource.join_relative(artifact_root, Relative("bar.html"))),
  )
  let (_, after_ws) = update(
    test_dispatch(),
    OpenFile("artifact/sub/ws.html:10"),
    model,
  )
  assert_eq(
    @dock.active_file(after_ws.dock_state()),
    Some(@resource.join_relative(ws_root, Relative("artifact/sub/ws.html"))),
  )
  assert_eq(
    parse_editor_position_suffix("artifact/foo.html:10:2"),
    ("artifact/foo.html", ":10:2", Some(@common.Range(10, 2, 10, 2))),
  )
  assert_eq(
    parse_editor_position_suffix("scratch/artifact/bar.html#L5"),
    ("scratch/artifact/bar.html", "#L5", Some(@common.Range(5, 1, 5, 1))),
  )
}

///|
test "Local reveal_file_target strips editor and office suffixes and isolates openseek:// worktree dirs" {
  let project_uri = @interop.ChannelId::Local.test_resource("/work/project")
  let worktree_uri = @interop.ChannelId::Local.test_resource(
    "/work/project/.worktrees/wt-rev",
  )
  let conv = test_conversation()
  let model = {
    ..test_model()
    .replace_conversation({
      ..conv,
      checkout: worktree_checkout(project_uri, "wt-rev"),
    })
    .with_dev(dev => {
      dev
      .with_workspaces([project_uri])
      .with_worktrees(
        project_uri,
        [
          {
            name: "wt-rev",
            sessions: [conv.session_id],
            path: Some(worktree_uri),
            present: true,
          },
        ],
        generation=1,
      )
    }),
    is_desktop: true,
  }
  assert_true(
    model.reveal_file_target("artifact/demo.html:10:2")
    is Some(Reference(root, rel)) &&
    root == project_uri &&
    rel == ".openseek/sessions/\{conv.session_id}/artifacts/demo.html",
  )
  assert_true(
    model.reveal_file_target("scratch/artifact/bar.html#L5")
    is Some(Reference(root, rel)) &&
    root == project_uri &&
    rel == ".openseek/sessions/\{conv.session_id}/scratch/artifact/bar.html",
  )
  assert_true(
    model.reveal_file_target("artifact/deck.pptx#slide=3")
    is Some(Reference(root, rel)) &&
    root == project_uri &&
    rel == ".openseek/sessions/\{conv.session_id}/artifacts/deck.pptx",
  )
  assert_true(
    model.reveal_file_target("docs/report.pdf#page=2")
    is Some(Reference(root, rel)) &&
    root == worktree_uri &&
    rel == "docs/report.pdf",
  )
  let ws_dir_uri = @resource.join_relative(
    worktree_uri,
    Relative("artifact/sub"),
  )
  assert_true(
    model.reveal_file_target(ws_dir_uri.to_string()) is Some(Resource(actual)) &&
    actual == ws_dir_uri,
  )
  // Known local resources outside the active worktree (e.g. session artifacts,
  // stdlib, or Windows drive paths) still reveal directly without going through
  // transcript reference parsing.
  let external_win_uri = @interop.ChannelId::Local.test_resource(
    "/c:/Users/feiha/Documents/OpenSeek/.openseek/sessions/s1/artifacts/moonbit-overview-1p.pdf",
  )
  assert_true(
    model.reveal_file_target(external_win_uri.to_string())
    is Some(Resource(actual)) &&
    actual == external_win_uri,
  )
  let remote_uri = @interop.ChannelId::Remote("other-host").test_resource(
    "/work/project/a.mbt",
  )
  assert_true(model.reveal_file_target(remote_uri.to_string()) is None)
}

///|
test "an unresolved host location does not imply a standalone artifact store" {
  let conv = test_conversation()
  let model = test_model().replace_conversation({
    ..conv,
    checkout: { ..conv.checkout, location: Unresolved(None), },
  })
  let file = @resource.join_relative(
    @common.ext_uri.dirname(conv.store()),
    Relative("sessions/\{conv.session_id}/artifacts/preview.pdf"),
  )
  assert_eq(model.session_file_target("artifact/preview.pdf"), None)
  assert_eq(model.host_session_artifact_root(file), None)
}

///|
test "Local standalone (No Project) conversations open, reveal, and share session artifacts" {
  guard @resource.of_path(@interop.Local, "/home/user/.openseek/conversation")
    is Some(store_root) else {
    fail("expected standalone store root")
  }
  guard @resource.of_path(
      @interop.Local,
      "/home/user/.openseek/conversation/workspaces",
    )
    is Some(workspaces_uri) else {
    fail("expected standalone workspaces URI")
  }
  guard @resource.of_path(
      @interop.Local,
      "/home/user/.openseek/conversation/workspaces/desktop-test",
    )
    is Some(checkout_uri) else {
    fail("expected standalone checkout URI")
  }
  let conv = test_conversation()
  let base = test_model().with_dev(dev => {
    ..dev,
    conversation_workspace: Some(workspaces_uri),
    conversation_directory: Some(
      (conv.session_id, Available(Some(checkout_uri))),
    ),
  })
  let standalone_checkout = match base.device_state(Local) {
    Some(dev) => dev.initial_checkout(workspaces_uri)
    None => fail("expected Local device state")
  }
  let model = {
    ..base.replace_conversation({ ..conv, checkout: standalone_checkout, }),
    is_desktop: true,
  }
  assert_eq(
    model.session_file_target("artifact/deck.pptx"),
    Some((store_root, "sessions/\{conv.session_id}/artifacts/deck.pptx")),
  )
  assert_true(
    model.reveal_file_target("artifact/preview.pdf#page=2")
    is Some(Reference(root, rel)) &&
    root == store_root &&
    rel == "sessions/\{conv.session_id}/artifacts/preview.pdf",
  )
  let artifact_uri = @resource.join_relative(
    store_root,
    Relative("sessions/\{conv.session_id}/artifacts/preview.pdf"),
  )
  assert_eq(model.host_session_artifact_root(artifact_uri), Some(store_root))
  assert_eq(model.workspace_file("artifact/preview.pdf"), Some(artifact_uri))
  // Clicking an artifact link in a standalone conversation advances navigation
  // and opens the resolved PDF/PPTX document in the right panel.
  let dispatch = test_dispatch()
  let (_, pending) = update(dispatch, OpenFile("artifact/preview.pdf"), model)
  assert_eq(pending.file_panel.file_link_generation, 1)
  let owner : @interop.ConversationKey = {
    channel: Local,
    session: conv.session_id,
  }
  let (_, opened) = update(
    dispatch,
    OpenPathResolved(
      FileOpenContext::new(owner, 1),
      Editor({ path: artifact_uri.path, line: None, column: None, }),
    ),
    pending,
  )
  assert_true(opened.right_panel_open)
  assert_eq(@dock.active_file(opened.dock_state()), Some(artifact_uri))
}
