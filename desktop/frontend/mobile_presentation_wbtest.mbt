///|
test "wide mobile chats never offer or open the terminal" {
  for base in [running_model(), integrated_cloud_model()] {
    let wide = { ..base, mobile: false, narrow: false, }
    let mobile = { ..wide, mobile: true, }
    let column = wide.chat_column()
    assert_true(
      wide.chat_header_actions(column).any(action => action is Terminal(..)),
    )
    assert_false(
      mobile.chat_header_actions(column).any(action => action is Terminal(..)),
    )
    let (_, next) = update(
      test_dispatch(),
      Terminal(@terminal.ToggleTerminal),
      mobile,
    )
    assert_false(next.terminal.is_open())
    assert_false(
      { ..mobile, terminal: maximized_terminal_for_task_status(), }.terminal_panel_visible(),
    )
  }
}

///|
test "running shell notices keep their command but cannot reveal a mobile terminal" {
  let base = test_model()
  let model = { ..with_running_shell(base, base.active()), mobile: true, }
  let input = model.composer_input()
  assert_true(
    input.presentation.context.any(row => {
      row
      is @composer.ShellCommandsRunning(commands=["ls"], show_terminal=false)
    }),
  )
  let (_, next) = update(
    test_dispatch(),
    ComposerAction(
      @composer.ShellTerminalRequested(identity=input.identity, index=0),
    ),
    model,
  )
  assert_true(next.terminal == model.terminal)
}

///|
test "inline project selection resolves the exact ID sent to the native picker" {
  let model = { ..test_model(), select_menu: Some(ProjectMenu(query="")), }
  let menu = model.inline_snapshot(None).unwrap()
  guard menu.fields["projects"] is [{ "id": String(id), .. }, ..] else {
    fail("missing project choice")
  }
  assert_true(
    menu.form.resolve(id, None) is Some(Open(ProjectMenuProjectChosen(root))) &&
    root == model.active().project(),
  )
  assert_true(
    menu.form.resolve("query", Some("lab"))
    is Some(Open(ProjectMenuQueryChanged("lab"))),
  )
}

///|
test "native subagent transcript distinguishes loading from a loaded reply" {
  let model = integrated_cloud_model()
  let child : CloudSubagents = {
    owner: model.cloud_identity().unwrap(),
    epoch: model.cloud.epoch,
    child: "child",
    preview: None,
    content: None,
  }
  let loading = { ..model, cloud_subagents: Some(child), }
    .inline_snapshot(None)
    .unwrap()
  assert_true(loading.fields["kind"] is String("subagent"))
  assert_true(loading.fields["loading"] is True)
  let reply : @transcript.TranscriptItem = {
    kind: Answer("finished"),
    ts: None,
    sequence: Some(1),
  }
  let loaded = {
      ..model,
      cloud_subagents: Some({ ..child, content: Some(Ok([reply])), }),
    }
    .inline_snapshot(None)
    .unwrap()
  assert_true(
    loaded.fields["messages"]
    is [{ "role": "assistant", "text": "finished", .. }],
  )
  assert_true(
    loaded.form.resolve("close", None) is Some(Open(CloseCloudSubagents)),
  )
}

///|
test "native review and artifact actions resolve against the originating transcript" {
  let model = desktop_model()
  let slot = model.transcript_slot().unwrap().key()
  let change = saved_review_selection("main.mbt")
  let review = model
    .inline_snapshot(
      Some({
        slot,
        generation: model.chat_navigation_generation,
        changes: [change],
      }),
    )
    .unwrap()
  assert_true(review.fields["kind"] is String("reviewChanges"))
  guard review.fields["changes"]
    is [{ "path": "main.mbt", "open": { "id": String(id), .. }, .. }] else {
    fail("missing review action")
  }
  assert_true(
    review.form.resolve(id, None)
    is Some(Open(TranscriptReviewChangesOpened(slot=target, selection~))) &&
    target == slot &&
    selection == change,
  )
  let (_, pending) = update(
    test_dispatch(),
    ArtifactFollowupRequested(
      slot~,
      prompt="Follow up",
      title="Artifact",
      snapshot=None,
    ),
    model,
  )
  let confirmation = pending.inline_snapshot(None).unwrap()
  assert_true(confirmation.fields["kind"] is String("artifactFollowup"))
  assert_true(confirmation.fields["prompt"] is String("Follow up"))
  assert_true(
    confirmation.form.resolve("confirm", None)
    is Some(Open(ArtifactFollowupConfirmed)),
  )
  assert_true(
    confirmation.form.resolve("cancel", None)
    is Some(Open(ArtifactFollowupDismissed)),
  )
}

///|
test "chat banners restore archived conversations and link scheduled sessions to the task" {
  let cloud = integrated_cloud_model()
  let archived = {
    ..cloud,
    cloud: {
      ..cloud.cloud,
      sessions: [{ ..cloud.cloud.sessions[0], archived: true, }],
    },
  }
  let banner = archived.native_chat_banner().unwrap()
  assert_true(banner.fields["kind"] is String("archived"))
  assert_true(
    banner.form.resolve("restore", None)
    is Some(
      CloudAction(@cloud.Edit(session="cloud-a", edit=Archive(false), ..)),
    ),
  )
  let host = test_model()
  let archived = host.replace_conversation({
    ..host.active(),
    record: ArchivedRecord,
  })
  assert_true(
    archived.native_chat_banner().unwrap().form.resolve("restore", None)
    is Some(UnarchiveSession(Local, "desktop-test")),
  )
  let scheduled = { ..host.active(), session_id: "scheduled-task", }
  let model = {
    ..host,
    active_session: scheduled.session_id,
    conversations: [scheduled],
  }
  let banner = model.native_chat_banner().unwrap()
  assert_true(banner.fields["kind"] is String("scheduled"))
  assert_true(banner.form.resolve("openSchedules", None) is Some(OpenSchedules))
}

///|
test "workspace checkout confirmation owns actions until it is dismissed" {
  let base = running_model()
  let checkout : @github.Checkout = {
    repository_url: "https://github.com/example/project",
    number: 1,
    url: "https://github.com/example/project/pull/1",
    updating: false,
    phase: Confirming,
    show_details: false,
  }
  let model = {
    ..base,
    right_panel_open: true,
    github: { ..base.github, checkout: Some(checkout), },
  }
  let panel = model.native_workspace_panel().unwrap()
  assert_true(
    panel.fields["confirmation"]
    is { "actions": [{ "id": "stash", .. }, ..], .. },
  )
  assert_true(
    panel.form.resolve("stash", None) is Some(Github(ConfirmCheckout(Stash))),
  )
  assert_true(
    panel.form.resolve("cancel", None) is Some(Github(CheckoutDialogClosed)),
  )
  assert_true(panel.form.resolve("close", None) is None)
}

///|
test "a split pane keeps transcript actions available until the terminal covers the chat" {
  let dispatch = test_dispatch()
  let files = {
    ..running_model(),
    window_focused: true,
    narrow: false,
    right_panel_open: true,
    right_panel_expanded: false,
  }
  assert_true(files.mobile_presentation().transcript_visible)
  let (_, docked) = update(dispatch, Terminal(@terminal.ToggleTerminal), files)
  assert_true(docked.mobile_presentation().transcript_visible)
  let (_, covered) = update(
    dispatch,
    Terminal(@terminal.ToggleMaximized),
    docked,
  )
  assert_false(covered.mobile_presentation().transcript_visible)
  let (_, restored) = update(
    dispatch,
    Terminal(@terminal.ToggleMaximized),
    covered,
  )
  assert_true(restored.mobile_presentation().transcript_visible)
}
