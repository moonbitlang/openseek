///|
test "sidebar preserves the focused host storage error in desktop and browser views" {
  let remote : @interop.ChannelId = Remote("storage-test")
  for desktop in [true, false] {
    let base = {
      ..test_model(),
      is_desktop: desktop,
      cloud: {
        ..test_model().cloud,
        notice: Some(EngineDetail("cloud notice")),
      },
      devices: test_model().devices +
      [
        Device::active({
          ..empty_device_state(remote),
          chat_root: Some(Err("remote disk unavailable")),
        }),
      ],
    }
    let base = base.replace_device({
      ..base.dev(),
      chat_root: Some(Err("local permission denied")),
    })
    for
      (channel, message) in [
        (@interop.Local, "local permission denied"),
        (remote, "remote disk unavailable"),
      ] {
      let focused = { ..base, focused: channel, }
      assert_eq(focused.sidebar_component_input().notices, [
        "cloud notice",
        dynamic_text(focused.locale, DStorageUnavailable(message)),
      ])
      let recovered = focused.replace_device({
        ..focused.focused_device().unwrap(),
        chat_root: None,
      })
      assert_eq(recovered.sidebar_component_input().notices, ["cloud notice"])
    }
  }
}

///|
fn sidebar_project_for_test(model : Model) -> @project.Input raise {
  for entry in model.work_overview_entries(model.dev()) {
    if entry is @section.Project(project) {
      return project
    }
  }
  fail("missing project sidebar input")
}

///|
test "a fresh chat selects its project and materializes on first send" {
  let workspace = @interop.ChannelId::Local.test_project()
  let fresh = test_model().with_dev(dev => {
    ..dev,
    active_store: Some(workspace),
  })
  let fresh_project = sidebar_project_for_test(fresh)
  assert_eq(fresh_project.activation, Some("desktop-test"))
  assert_true(fresh_project.host is None)
  assert_true(fresh_project.conversations.is_empty())

  // Typing still belongs to the new-chat page; it does not manufacture a
  // selected child row before the user submits anything.
  let typed = fresh.replace_conversation({
    ..fresh.active(),
    task: "Explain the sidebar state",
    composer_draft_present: true,
  })
  assert_true(sidebar_project_for_test(typed).conversations.is_empty())

  let (_, submitted) = update(test_dispatch(), Send, typed)
  let submitted_project = sidebar_project_for_test(submitted)
  assert_eq(submitted_project.conversations.length(), 1)
  assert_eq(
    submitted_project.conversations[0].label,
    "Explain the sidebar state",
  )
  assert_true(submitted_project.conversations[0].active)
}

///|
test "a workspace row reuses streamed prose but updates for an approval and the first title" {
  let running = running_model()
  let conv = running.active()
  let streaming = running.replace_conversation({
    ..conv,
    turn: { ..conv.turn, live: { ..conv.turn.live, response: Some("delta"), }, },
  })
  assert_true(streaming.same_workspace_overview(running))
  assert_true(
    streaming.work_project_inputs(streaming.dev()) ==
    running.work_project_inputs(running.dev()),
  )
  let waiting = streaming.replace_conversation({
    ..streaming.active(),
    pending_approval: Some({
      id: "permission",
      run_id: Some("r7"),
      tool_name: "read",
      detail: "file",
      body: None,
      answered: false,
    }),
  })
  assert_false(waiting.same_workspace_overview(streaming))
  assert_true(
    waiting.work_project_inputs(waiting.dev())[0].conversations[0].run_mark
    is NeedsInputMark,
  )
  let named = waiting.replace_conversation({
    ..waiting.active(),
    messages: [
      {
        kind: User(content=Content([Text("First committed title")])),
        ts: None,
        sequence: Some(1),
      },
    ],
  })
  assert_false(named.same_workspace_overview(waiting))
  assert_eq(
    named.work_project_inputs(named.dev())[0].conversations[0].label,
    "First committed title",
  )
}

///|
test "subrun transcripts are omitted from the sidebar before and after inventory refresh" {
  let workspace = @interop.ChannelId::Local.test_project()
  for parent_listed in [false, true] {
    let page = subrun_page(active="desktop-test-sr-1")
    let page = page
      .replace_conversation({
        ..subrun_child_of(page),
        messages: [
          {
            kind: User(content=Content([Text("The criteria under audit")])),
            ts: None,
            sequence: None,
          },
        ],
      })
      .with_dev(dev => {
        ..dev,
        active_store: Some(workspace),
        sessions: if parent_listed {
          [
            {
              id: "desktop-test",
              title: Some("<user_mentions>"),
              workspace,
              workspace_name: "work",
              updated_at_ms: Some(1.0),
              model_settings: None,
              pull_requests: [],
            },
          ]
        } else {
          []
        },
      })
    let project = sidebar_project_for_test(page)
    assert_eq(project.conversations.length(), 1)
    assert_eq(project.conversations[0].id.conversation(), "desktop-test")

    // Once the host lists both records, only the parent remains in the sidebar.
    let refreshed = page.with_dev(dev => {
      ..dev,
      sessions: [
        {
          id: "desktop-test",
          title: Some("<user_mentions>"),
          workspace,
          workspace_name: "work",
          updated_at_ms: Some(1.0),
          model_settings: None,
          pull_requests: [],
        },
        {
          id: "desktop-test-sr-1",
          title: Some("The criteria under audit"),
          workspace,
          workspace_name: "work",
          updated_at_ms: Some(2.0),
          model_settings: None,
          pull_requests: [],
        },
      ],
    })
    let project = sidebar_project_for_test(refreshed)
    assert_eq(project.conversations.length(), 1)
    assert_eq(project.conversations[0].id.conversation(), "desktop-test")
  }
}

///|
test "a `!` command displays as its command line, not its envelope" {
  let envelope = @command_context.encode(
    "ls -la",
    Ok({ exit_code: Some(0), text: "total 0\n", output_limit_reached: false, }),
  )
  assert_eq(user_display_text(envelope), "$ ls -la")
  assert_eq(user_display_text("plain prompt"), "plain prompt")
  // As an editable draft it keeps its output.
  assert_eq(editable_text(envelope), envelope)
  assert_eq(editable_text("plain prompt"), "plain prompt")
}

///|
test "a conversation with a ! command in flight has begun and is kept" {
  let fresh = test_conversation()
  assert_false(fresh.has_begun())
  assert_true(fresh.draft_empty())
  let running = {
    ..fresh,
    shell_commands: [{ id: "page-submission-1", command: "moon test", }],
  }
  assert_true(running.has_begun())
  assert_false(running.draft_empty())
}

///|
test "ICP filing link only shows on moonbit365.cn Cloud views" {
  assert_true(is_icp_filing_host(desktop=false, Some("moonbit365.cn")))
  assert_false(is_icp_filing_host(desktop=true, Some("moonbit365.cn")))
  assert_false(
    is_icp_filing_host(desktop=false, android=true, Some("moonbit365.cn")),
  )
  assert_false(
    is_icp_filing_host(
      desktop=false,
      native_sidebar=true,
      Some("moonbit365.cn"),
    ),
  )
  assert_false(is_icp_filing_host(desktop=false, Some("moonbit365.com")))
  assert_false(is_icp_filing_host(desktop=false, Some("www.moonbit365.cn")))
  assert_false(is_icp_filing_host(desktop=false, None))

  let base = { ..test_model(), is_desktop: false, show_icp_filing: true, }
  assert_false(base.cloud_icp_filing_visible())

  let signed_out_cloud = {
    ..base,
    selected_conversation: None,
    navigation: {
      ..base.navigation,
      location: @routes.parse("/cloud").to_option(),
    },
  }
  assert_true(signed_out_cloud.cloud_icp_filing_visible())
  assert_false(
    { ..signed_out_cloud, show_icp_filing: false, }.cloud_icp_filing_visible(),
  )

  let signed_in_cloud = {
    ..integrated_cloud_model(),
    is_desktop: false,
    show_icp_filing: true,
  }
  assert_true(signed_in_cloud.cloud_icp_filing_visible())
}

///|
test "unsent workspace drafts never appear as sidebar rows even when off screen" {
  let workspace = @interop.ChannelId::Local.test_project()
  let other = @interop.ChannelId::Local.test_resource("/other-project")
  let base = test_model()
    .with_dev(dev => {
      ..dev.with_workspaces([workspace, other]),
      active_store: Some(workspace),
    })
    .replace_conversation({
      ..test_conversation(),
      task: "Unsent draft in project A",
      composer_draft_present: true,
    })
    .replace_conversation({
      ..empty_conversation(Local, "other-draft", other),
      mentions: [{ ref_: File(path="src/main.mbt"), range: None, }],
    })
  // Switch to the other project so project A's draft is off screen.
  let switched = base.activate(Local, "other-draft", other)
  assert_true(switched.find_conversation(Local, "desktop-test") is Some(_))
  let entries = switched.work_overview_entries(switched.dev())
  for entry in entries {
    if entry is @section.Project(project) {
      assert_true(project.conversations.is_empty())
    }
  }
}

///|
test "unlisted conversation labels never fall back to the product name" {
  let empty = test_conversation()
  assert_eq(unlisted_conversation_label(locale=English, empty), "New chat")
  assert_eq(
    unlisted_conversation_label(locale=SimplifiedChinese, empty),
    "新建对话",
  )
  let shell_running = {
    ..empty,
    shell_commands: [{ id: "sub-1", command: "moon test", }],
  }
  assert_eq(
    unlisted_conversation_label(locale=English, shell_running),
    "$ moon test",
  )
  let mention_only = {
    ..empty,
    mentions: [{ ref_: File(path="src/main.mbt"), range: None, }],
  }
  assert_eq(
    unlisted_conversation_label(locale=English, mention_only),
    "@src/main.mbt",
  )
}

///|
test "selected_conversation_title retains the selected conversation title during loading and failure" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_project()
  let base = test_model().with_dev(dev => {
    ..dev,
    sessions: [
      {
        id: "desktop-loading",
        title: Some("Investigate parser bug"),
        workspace,
        workspace_name: "work",
        updated_at_ms: Some(1.0),
        model_settings: None,
        pull_requests: [],
      },
    ],
    archived: [
      {
        id: "desktop-archived",
        title: Some("Old release notes"),
        workspace,
        workspace_name: "work",
        updated_at_ms: Some(1.0),
        model_settings: None,
        pull_requests: [],
      },
    ],
  })
  // Live host conversation keeps its catalog title while loading and after load failure.
  let (_, loading) = update(
    dispatch,
    OpenSession(@interop.ChannelId::Local, "desktop-loading"),
    base,
  )
  assert_true(
    loading.loading_conversation
    is Some({ channel: Local, session: "desktop-loading", }),
  )
  assert_eq(loading.selected_conversation_title(), "Investigate parser bug")
  let failure = SessionLoadFailed(
    session="desktop-loading",
    message="no such file",
    generation=1,
  )
  let (_, retry2) = update_dev(dispatch, failure, loading)
  assert_eq(retry2.selected_conversation_title(), "Investigate parser bug")
  let (_, retry3) = update_dev(dispatch, failure, retry2)
  let (_, failed) = update_dev(dispatch, failure, retry3)
  assert_true(failed.conversation_load_failure is Some(_))
  assert_eq(failed.selected_conversation_title(), "Investigate parser bug")
  // Archived host conversation also retains its catalog title while loading and after failure.
  let (_, loading_archived) = update(
    dispatch,
    OpenArchivedSession(
      @interop.ChannelId::Local,
      session="desktop-archived",
      workspace~,
    ),
    base,
  )
  assert_eq(loading_archived.selected_conversation_title(), "Old release notes")
  let archived_failure = SessionLoadFailed(
    session="desktop-archived",
    message="archive unreadable",
    generation=1,
  )
  let (_, a2) = update_dev(dispatch, archived_failure, loading_archived)
  let (_, a3) = update_dev(dispatch, archived_failure, a2)
  let (_, archived_failed) = update_dev(dispatch, archived_failure, a3)
  assert_true(
    archived_failed.find_conversation(
      @interop.ChannelId::Local,
      "desktop-archived",
    )
    is Some({ sync: ReloadFailed(..), .. }),
  )
  assert_eq(archived_failed.selected_conversation_title(), "Old release notes")
  // Cloud conversation retains its sidebar title while loading and after load failure.
  let cloud_base = {
    ..integrated_cloud_model(),
    selected_conversation: None,
    cloud: { ..integrated_cloud_model().cloud, conversations: Map([]), },
  }
  let (_, cloud_loading) = update(
    dispatch,
    OpenCloudConversation(account="fixture-user", session="cloud-a"),
    cloud_base,
  )
  assert_eq(cloud_loading.selected_conversation_title(), "Cloud conversation")
  let request = cloud_loading.cloud.conversations.get("cloud-a").unwrap().request
  let (_, cloud_failed) = update(
    dispatch,
    CloudAction(@cloud.LoadFailed(3, "cloud-a", request, Unreachable)),
    cloud_loading,
  )
  assert_eq(cloud_failed.selected_conversation_title(), "Cloud conversation")
}

///|
test "same_sidebar_input isolates sidebar recomputation from local streaming deltas" {
  let running = running_model()
  let conv = running.active()
  let streaming = running.replace_conversation({
    ..conv,
    turn: {
      ..conv.turn,
      live: { ..conv.turn.live, response: Some("streaming delta"), },
    },
  })
  assert_true(streaming.same_sidebar_input(running))
  assert_true(SidebarInputDeps(streaming) == SidebarInputDeps(running))
  assert_eq(
    streaming.sidebar_component_input(),
    running.sidebar_component_input(),
  )
  // Sidebar-visible changes invalidate the cutoff.
  let settings_opened = { ..streaming, settings_open: true, }
  assert_false(settings_opened.same_sidebar_input(streaming))
  let (_, searched) = update(
    test_dispatch(),
    SessionSearch(Changed("alpha")),
    streaming,
  )
  assert_false(searched.same_sidebar_input(streaming))
  let recent_layout = {
    ..streaming,
    display: { ..streaming.display, work_sidebar_layout: RecentConversations, },
  }
  assert_false(recent_layout.same_sidebar_input(streaming))
  let noticed = {
    ..streaming,
    cloud: { ..streaming.cloud, notice: Some(EngineDetail("sync error")), },
  }
  assert_false(noticed.same_sidebar_input(streaming))
}

///|
test "same_sidebar_input isolates sidebar recomputation from Cloud streaming deltas" {
  let base = integrated_cloud_model()
  let id = base.cloud.sessions[0].id
  guard base.cloud.conversations.get(id) is Some(conv) else {
    fail("missing fixture cloud conversation")
  }
  let generating = {
    ..base,
    cloud: base.cloud.replace(id, {
      ..conv,
      generating: true,
      unseen_finish: false,
    }),
  }
  let generating_conv = generating.cloud.conversations.get(id).unwrap()
  let streaming = {
    ..generating,
    cloud: generating.cloud.replace(id, {
      ..generating_conv,
      last_seq: Some(42),
      live: { ..generating_conv.live, response: Some("cloud streaming chunk"), },
    }),
  }
  assert_true(streaming.same_sidebar_input(generating))
  assert_true(SidebarInputDeps(streaming) == SidebarInputDeps(generating))
  assert_eq(
    streaming.sidebar_component_input(),
    generating.sidebar_component_input(),
  )
  // Lifecycle changes on the Cloud conversation invalidate the cutoff.
  let finished = {
    ..streaming,
    cloud: streaming.cloud.replace(id, {
      ..generating_conv,
      generating: false,
      unseen_finish: true,
    }),
  }
  assert_false(finished.same_sidebar_input(streaming))
  let loading = {
    ..streaming,
    cloud: streaming.cloud.replace(id, { ..generating_conv, loading: true, }),
  }
  assert_false(loading.same_sidebar_input(streaming))
}
