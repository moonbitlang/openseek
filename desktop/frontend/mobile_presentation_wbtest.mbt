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
    let (_, next) = update(test_dispatch(), ToggleTerminal, mobile)
    assert_false(next.terminal_panel.open)
    assert_false(
      { ..mobile, terminal_panel: maximized_terminal_for_task_status(), }.terminal_panel_visible(),
    )
  }
}

///|
test "running shell notices keep their command but cannot reveal a mobile terminal" {
  let base = test_model()
  let model = { ..with_running_shell(base, base.active()), mobile: true, }
  let input = model.composer_input()
  assert_true(input.shell is @composer.ShellUnavailable)
  assert_true(
    input.presentation.context.any(row => {
      row
      is @composer.ShellCommandsRunning(
        commands=[{ id: "s1", command: "ls", }],
        show_terminal=false,
      )
    }),
  )
  let (_, next) = update(
    test_dispatch(),
    ComposerAction(
      @composer.ShellTerminalRequested(identity=input.identity, id="s1"),
    ),
    model,
  )
  assert_eq(next.terminal_panel, model.terminal_panel)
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
  let (_, docked) = update(dispatch, ToggleTerminal, files)
  assert_true(docked.mobile_presentation().transcript_visible)
  let (_, covered) = update(
    dispatch,
    TerminalPanelAction(@terminal.ToggleMaximized),
    docked,
  )
  assert_false(covered.mobile_presentation().transcript_visible)
  let (_, restored) = update(
    dispatch,
    TerminalPanelAction(@terminal.ToggleMaximized),
    covered,
  )
  assert_true(restored.mobile_presentation().transcript_visible)
}

///|
test "native document toolbar retains the single-row header on binary notices" {
  let dispatch = test_dispatch()
  let base = { ..running_model(), narrow: true, }
  let path = @resource.join_relative(
    file_ctx(base).root().unwrap(),
    Relative("archive.bin"),
  )
  let (_, opened) = show_editor_resource(
    dispatch,
    base,
    path,
    None,
    file_link_generation=base.file_panel.file_link_generation,
  )
  let loading = opened.native_document_toolbar().unwrap()
  assert_true(loading.fields["loading"] is True)
  assert_true(
    loading.form.resolve("close", None) is Some(NavigateBackRightPanel),
  )

  let docs = opened.file_panel.docs.copy()
  docs[path] = { ..docs[path], state: TabBinary, }
  let ready = { ..opened, file_panel: { ..opened.file_panel, docs, }, }
  let toolbar = ready.native_document_toolbar().unwrap()
  assert_true(toolbar.fields.get("zoom") is None)
  assert_true(toolbar.fields.get("pages") is None)
  assert_true(toolbar.form.resolve("share", None) is Some(ShareFile(_)))
  assert_true(
    toolbar.form.resolve("close", None) is Some(NavigateBackRightPanel),
  )
}

///|
test "mobile chat menu puts Project files first while keeping desktop Show panel title" {
  let cloud_base = integrated_cloud_model()
  let model = {
    ..cloud_base,
    is_desktop: false,
    locale: SimplifiedChinese,
    console: {
      ..cloud_base.console,
      auth: AuthSignedIn(login="octocat", avatar=""),
    },
  }
  let header = model.native_chat_header().unwrap()
  let encoded = ToJson::to_json(ChatHeaderMenu::{ token: "tok", header, })
  guard encoded
    is {
      "actions": [
        { "id": String("panel"), "title": String("项目文件"), .. },
        ..,
      ],
      ..
    } else {
    fail("expected panel first with localized Project files title")
  }
  assert_eq(model.chat_panel_toggle().title(English), "Show panel")
}

///|
test "workspace panel tracks active section selection, domestic GitHub gate, and origin-aware return stack" {
  let dispatch = test_dispatch()
  let base = { ..running_model(), narrow: true, }
  let root = file_ctx(base).root().unwrap()
  let path = @resource.join_relative(root, Relative("src/main.mbt"))

  // Opening a file directly from chat returns straight to chat on Back,
  // while the document toolbar's title switcher still offers direct workspace navigation.
  let (_, chat_opened) = open_editor_resource(dispatch, base, path, None)
  assert_true(chat_opened.right_panel_open)
  let doc_toolbar = chat_opened
    .native_document_toolbar_with(workspace_switcher=true)
    .unwrap()
  assert_true(
    doc_toolbar.fields["launcher"] is Array(items) &&
    items.any(item => item is { "id": String("files"), .. }) &&
    items.any(item => item is { "id": String("changes"), .. }) &&
    !items.any(item => item is { "selected": True, .. }) &&
    !items.any(item => item is { "id": String("search"), .. }),
  )
  assert_true(
    doc_toolbar.form.resolve("files", None)
    is Some(ExplorerRequested(ExplorerFiles)),
  )
  assert_true(doc_toolbar.form.resolve("browseFiles", None) is None)
  assert_true(
    chat_opened.native_document_toolbar_with(workspace_switcher=false).unwrap().fields.get(
      "launcher",
    )
    is None,
  )
  let (_, chat_returned) = update(dispatch, NavigateBackRightPanel, chat_opened)
  assert_false(chat_returned.right_panel_open)

  // Changes -> Search -> File pops File -> Search -> Changes -> Chat.
  let (_, changes) = update(
    dispatch,
    ExplorerRequested(ExplorerChanges),
    chat_returned,
  )
  let changes_panel = changes.native_workspace_panel().unwrap()
  assert_eq(changes_panel.fields["section"], Json::string("changes"))
  assert_true(
    changes_panel.fields["launcher"] is Array(items) &&
    items.any(item => item is { "id": String("changes"), "selected": True, .. }),
  )
  let domestic_panel = { ..changes, is_desktop: false, domestic_site: true, }
    .native_workspace_panel()
    .unwrap()
  assert_false(
    domestic_panel.fields["launcher"] is Array(items) &&
    items.any(item => item is { "id": String("github"), .. }),
  )

  let (_, search) = update(dispatch, ExplorerRequested(ExplorerSearch), changes)
  let search_panel = search.native_workspace_panel().unwrap()
  assert_eq(search_panel.fields["section"], Json::string("search"))
  assert_true(
    search_panel.fields["search"]
    is { "id": String("searchQuery"), "placeholder": String(_), .. },
  )
  assert_true(
    search_panel.form.resolve("searchQuery", Some("touch-action"))
    is Some(FileEditor(Search(_))),
  )
  let (_, from_search_file) = open_editor_resource(dispatch, search, path, None)
  assert_true(from_search_file.dock_state().active is Some(File(_)))

  let (_, back_to_search) = update(
    dispatch,
    NavigateBackRightPanel,
    from_search_file,
  )
  assert_true(
    back_to_search.right_panel_open &&
    back_to_search.dock_state().active is Some(FilePicker) &&
    back_to_search.file_panel.explorer_mode is ExplorerSearch,
  )
  let (_, back_to_changes) = update(
    dispatch,
    NavigateBackRightPanel,
    back_to_search,
  )
  assert_true(
    back_to_changes.right_panel_open &&
    back_to_changes.dock_state().active is Some(FilePicker) &&
    back_to_changes.file_panel.explorer_mode is ExplorerChanges,
  )
  let (_, back_to_chat) = update(
    dispatch,
    NavigateBackRightPanel,
    back_to_changes,
  )
  assert_false(back_to_chat.right_panel_open)

  // Changes list emits native grouped rows with status badges and resolves taps.
  let with_changes = {
    ..changes,
    file_panel: {
      ..changes.file_panel,
      changes: ChangeListReady(
        repository=true,
        files=[
          {
            path: Relative("desktop/frontend/update.mbt"),
            original_path: None,
            index_status: " ",
            worktree_status: "M",
            kind: ChangeModified,
          },
        ],
        refreshing=false,
        refresh_again=false,
      ),
    },
  }
  let ready_changes = with_changes.native_workspace_panel().unwrap()
  assert_eq(ready_changes.fields["badge"], Json::string("1"))
  guard ready_changes.fields["list"]
    is {
      "loading": False,
      "groups": [
        {
          "rows": [
            {
              "id": String(row_id),
              "title": String("update.mbt"),
              "detail": String("desktop/frontend"),
              "icon": String("code"),
              "badge": String("M"),
              "badgeTone": String("modified"),
              ..
            },
          ],
          ..
        },
      ],
      ..
    } else {
    fail("expected native changes list group and row")
  }
  assert_true(
    ready_changes.form.resolve(row_id, None)
    is Some(FileEditor(ChangedFileSelected(_))),
  )
}
