///|
fn work_after_cloud() -> Model raise {
  let model = integrated_cloud_model()
    .with_active_project(Some(@interop.ChannelId::Local.test_project()))
    .with_listed(["desktop-test"])
  let (_, model) = update(
    test_dispatch(),
    OpenSession(Local, "desktop-test"),
    model,
  )
  model.replace_conversation({
    ..model.active(),
    task: "half-written follow-up",
    run: Starting(submission_id="in-flight"),
  })
}

///|
test "the mode switch moves the column between Cloud home and Work new chat" {
  let work = work_after_cloud()
  assert_true(work.sidebar_mode is WorkMode)
  assert_true(work.navigation.location is Some({ target: Session(_), .. }))

  let (_, chat) = update(test_dispatch(), SidebarModeSelected(ChatMode), work)
  assert_true(chat.sidebar_mode is ChatMode)
  assert_true(chat.cloud_selected() && chat.cloud_identity() is None)
  assert_true(chat.navigation.location is Some({ target: Cloud, .. }))
  assert_true(chat.chat_navigation_generation > work.chat_navigation_generation)

  // Returning to the same Work session (e.g. via browser Back) restores Work.
  let (_, reopened) = update(
    test_dispatch(),
    Navigation(
      Browser({ path: work.navigation.location.unwrap().path().unwrap(), }),
    ),
    chat,
  )
  assert_true(reopened.sidebar_mode is WorkMode)
  assert_eq(reopened.active_session, "desktop-test")

  let (_, back) = update(test_dispatch(), SidebarModeSelected(WorkMode), chat)
  assert_true(back.sidebar_mode is WorkMode)
  assert_false(back.cloud_selected())
  assert_true(back.navigation.location is Some({ target: ChatNew, .. }))
  assert_true(back.chat_navigation_generation > chat.chat_navigation_generation)
  // Leaving the Work conversation kept its draft and run intact in state.
  let saved = back.find_conversation(Local, "desktop-test").unwrap()
  assert_eq(saved.task, "half-written follow-up")
  assert_true(saved.run is Starting(submission_id="in-flight"))
}

///|
test "picking the mode already on screen leaves the column and intents alone" {
  let work = work_after_cloud()
  let (_, same) = update(test_dispatch(), SidebarModeSelected(WorkMode), work)
  assert_true(same.navigation.location == work.navigation.location)
  assert_eq(same.chat_navigation_generation, work.chat_navigation_generation)
  assert_eq(same.active_session, work.active_session)
}

///|
test "Work layout selection is a display preference, not navigation" {
  let work = work_after_cloud()
  assert_true(work.display.work_sidebar_layout is BrowseByProject)
  let (_, changed) = update(
    test_dispatch(),
    WorkSidebarLayoutChanged("recent"),
    { ..work, select_menu: Some(WorkSidebarLayoutMenu), },
  )
  assert_true(changed.display.work_sidebar_layout is RecentConversations)
  assert_true(changed.select_menu is None)
  assert_true(changed.navigation.location == work.navigation.location)
}

///|
test "the narrow drawer stays open across a mode switch" {
  let work = { ..work_after_cloud(), narrow: true, }.with_sidebar_open(true)
  let (_, chat) = update(test_dispatch(), SidebarModeSelected(ChatMode), work)
  assert_true(chat.cloud_selected())
  assert_true(chat.sidebar_open())
  let (_, back) = update(test_dispatch(), SidebarModeSelected(WorkMode), chat)
  assert_false(back.cloud_selected())
  assert_true(back.sidebar_open())
}

///|
test "a page without a host stays in Chat without navigating" {
  let cloud = integrated_cloud_model()
  let cloud = {
    ..cloud,
    is_desktop: false,
    console: { ..cloud.console, page_device: None, },
    devices: [],
  }
  let (_, picked) = update(
    test_dispatch(),
    SidebarModeSelected(WorkMode),
    cloud,
  )
  assert_true(picked.sidebar_mode is ChatMode)
  assert_true(picked.navigation.location == cloud.navigation.location)
  assert_eq(picked.chat_navigation_generation, cloud.chat_navigation_generation)
}

///|
test "signed-out Cloud home keeps Chat over the Codex thread it replaced" {
  let codex = @codex.State::from_thread_snapshot({
    "thread": {
      "id": "codex-thread-1",
      "cwd": "/work",
      "projectRoot": "/work",
      "preview": "Codex task",
      "updatedAt": 2000,
      "turns": [],
    },
  })
  let model = test_model().with_active_project(
    Some(@interop.ChannelId::Local.test_project()),
  )
  let thread = {
    ..model,
    codex,
    screen: Codex,
    navigation: {
      ..model.navigation,
      location: Some({
        device: model.console.page_device,
        target: Thread("codex-thread-1"),
      }),
    },
    sidebar_revealed: Some((WorkMode, "codex-thread-1")),
  }
  let (_, chat) = update(test_dispatch(), SidebarModeSelected(ChatMode), thread)
  assert_true(chat.navigation.location is Some({ target: Cloud, .. }))
  assert_true(chat.sidebar_mode is ChatMode)
}
