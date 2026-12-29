///|
fn integrated_cloud_model() -> Model {
  let state = {
    ..@cloud.State::empty(),
    user_id: Some("fixture-user"),
    epoch: 3,
    sessions: [
      {
        id: "cloud-a",
        title: Some("Cloud conversation"),
        updated_at: Some(100),
        location: Known(Standalone),
        github_resource: None,
        scheduled: false,
        pull_requests: [],
        generating: false,
        archived: false,
        approval: "ask",
        model: @deepseek.V4Flash,
        thinking: @protocol.ThinkingHigh,
      },
    ],
  }
  let model = {
    ..test_model(),
    cloud: state,
    account: Some({
      token: "ts_fixture",
      user: { user_id: "fixture-user", login: "octocat", avatar_url: "", },
    }),
    is_desktop: true,
  }.with_host_endpoint(deepseek_key_saved=false)
  let (_, model) = update(
    test_dispatch(),
    OpenCloudConversation(account="fixture-user", session="cloud-a"),
    model,
  )
  let request = model.cloud.conversations.get("cloud-a").unwrap().request
  let (_, model) = update(
    test_dispatch(),
    CloudAction(
      @cloud.Loaded(3, "cloud-a", request, {
        prediction: None,
        session: {
          version: None,
          id: None,
          system_prompt: None,
          events: Some([
            {
              sequence: 1,
              ts: Some(100),
              item: @protocol.Assistant({
                content: "Cloud answer",
                reasoning_content: None,
                tool_calls: None,
                is_replay: None,
              }),
            },
          ]),
        },
        etag: None,
        offset: None,
        messages: [
          {
            task_id: "finished-task",
            kind: "assistant_message",
            data: { "content": "Cloud answer" },
            engine_sequence: None,
            created_at: 100,
          },
        ],
        generating: false,
      }),
    ),
    model,
  )
  model.with_cloud_baseline("cloud-a")
}

///|
fn Model::with_cloud_baseline(self : Model, session : String) -> Model {
  let conversations = self.cloud.conversations.copy()
  conversations[session] = {
    ..conversations[session],
    last_seq: Some(0),
    client_tools_ready: true,
  }
  { ..self, cloud: { ..self.cloud, conversations, }, }
}

///|
test "a second identical prompt survives pagination until its own Cloud history arrives" {
  let model = integrated_cloud_model().with_cloud_baseline("cloud-a")
  let text = "same request"
  let draft : @composer.Draft = { task: text, mentions: [], images: [], }
  let (_, sent) = update(
    test_dispatch(),
    ComposerAction(
      @composer.DraftSubmitted(identity=model.composer_input().identity, draft~),
    ),
    model,
  )
  let previous : @cloud.Record = {
    task_id: "first",
    kind: "user",
    data: { "content": text },
    created_at: 10,
    engine_sequence: None,
  }
  let conversation = {
    ..sent.cloud.conversations["cloud-a"],
    records: [previous],
  }
  fn copies(conversation : @cloud.Conversation) -> Int32 {
    cloud_transcript_rows(Some(conversation), English)
    .filter(row => row.item.kind is User(content~) && content.text() == text)
    .length()
  }
  assert_eq(copies(conversation), 2)
  let older = {
    ..previous,
    task_id: "older",
    created_at: 1,
    data: { "content": "older" },
  }
  assert_eq(copies({ ..conversation, records: [older, previous], }), 2)
  let linked = { ..previous, engine_sequence: Some(7), }
  let conversation = {
    ..conversation,
    records: [older, linked],
    document: {
      ..conversation.document,
      events: Some([
        {
          sequence: 7,
          ts: Some(10),
          item: @protocol.User({
            content: Content([Text(text)]),
            submission_id: None,
          }),
        },
      ]),
    },
  }
  assert_eq(copies(conversation), 2)
  let next = { ..previous, task_id: "second", created_at: 11, }
  assert_eq(
    copies({
      ..conversation,
      records: [older, linked, next],
      pending: None,
      submission_sequence: conversation.submission_sequence + 1,
    }),
    2,
  )
}

///|
test "Cloud selection after Settings wins over the previous navigation destination" {
  let dispatch = test_dispatch()
  let model = integrated_cloud_model()
  let (_, settings) = update(dispatch, OpenSetup, model)
  assert_true(settings.settings_open && settings.settings_section is General)
  let (_, cloud) = update(
    dispatch,
    OpenCloudConversation(account="fixture-user", session="cloud-a"),
    settings,
  )
  assert_true(cloud.screen is Chat)
  assert_true(cloud.cloud_identity() == model.cloud_identity())
  let initial = {
    ..model,
    is_desktop: false,
    devices: [],
    console: { ..model.console, page_device: None, },
  }
  let snapshot : @navigation_browser.Snapshot = {
    path: "/cloud/session/cloud-b",
  }
  let (_, direct) = update(dispatch, Navigation(Browser(snapshot)), initial)
  let (_, repeated) = update(dispatch, Navigation(Browser(snapshot)), initial)
  assert_true(direct.cloud == repeated.cloud)
  assert_true(direct.navigation == repeated.navigation)
  assert_true(
    direct.cloud_identity() ==
    Some(@interop.Cloud(account="fixture-user", session="cloud-b")),
  )
  assert_false(initial.cloud.conversations.contains("cloud-b"))
  let (_, home) = update(
    dispatch,
    Navigation(Browser({ path: "/cloud", })),
    direct,
  )
  assert_true(home.cloud_selected() && home.cloud_identity() is None)
  assert_true(home.cloud_draft_identity() is Some(_))
  assert_false(home.cloud.creating_session())
}

///|
test "navigation restores Cloud across Settings and Work without losing its identity" {
  let dispatch = test_dispatch()
  let model = integrated_cloud_model()
  let (_, settings) = update(dispatch, OpenSetup, model)
  let (_, back) = update(dispatch, CloseSettings, settings)
  assert_true(back.screen is Chat)
  assert_true(back.cloud_identity() == model.cloud_identity())
  let (_, work) = update(dispatch, OpenSession(Local, "desktop-test"), back)
  assert_true(work.host_selection() is Some({ session: "desktop-test", .. }))
  let (_, cloud) = update(
    dispatch,
    OpenCloudConversation(account="fixture-user", session="cloud-a"),
    work,
  )
  assert_true(cloud.screen is Chat)
  assert_true(cloud.cloud_identity() == model.cloud_identity())
}

///|
test "Cloud navigation works in a browser without any host device" {
  let dispatch = test_dispatch()
  let cloud = integrated_cloud_model()
  let model = {
    ..cloud,
    is_desktop: false,
    devices: [],
    console: { ..cloud.console, page_device: None, },
    navigation: AppNavigation::empty(),
  }
  let (_, first) = update(
    dispatch,
    OpenCloudConversation(account="fixture-user", session="cloud-a"),
    model,
  )
  let (_, settings) = update(dispatch, OpenSetup, first)
  let (_, second) = update(
    dispatch,
    OpenCloudConversation(account="fixture-user", session="cloud-b"),
    settings,
  )
  assert_false(second.sidebar_tool_dialog_open())
  assert_true(
    second.cloud_identity()
    is Some(@interop.Cloud(account="fixture-user", session="cloud-b")),
  )
}

///|
test "Cloud navigation restores Settings while the host is offline" {
  let dispatch = test_dispatch()
  let cloud = integrated_cloud_model().with_dev(dev => {
    ..dev,
    bridge: BridgeLost("offline"),
  })
  let (_, settings) = update(dispatch, OpenSetup, cloud)
  let (_, reopened) = update(
    dispatch,
    OpenCloudConversation(account="fixture-user", session="cloud-a"),
    settings,
  )
  assert_false(reopened.sidebar_tool_dialog_open())
  assert_true(reopened.cloud_identity() == cloud.cloud_identity())
  assert_true(reopened.navigation.phase is Active)
}

///|
test "navigation cannot restore another account's Cloud conversation" {
  let dispatch = test_dispatch()
  let cloud = integrated_cloud_model()
  let (_, settings) = update(dispatch, OpenSetup, cloud)
  let other = {
    ..settings,
    selected_conversation: None,
    account: Some({
      token: "ts_other",
      user: { user_id: "other-user", login: "other", avatar_url: "", },
    }),
    cloud: { ..@cloud.State::empty(), user_id: Some("other-user"), },
  }
  let (_, back) = activate_navigation(dispatch, {
    ..other,
    navigation: { ..other.navigation, phase: Waiting, },
  })
  assert_true(back.navigation.phase is Missing)
  assert_true(back.cloud_identity() is None)
  assert_true(back.account == other.account)
  assert_true(back.cloud.conversations.is_empty())
}

///|
test "another conversation prevents a pending Cloud creation from taking foreground later" {
  let dispatch = test_dispatch()
  let cloud = integrated_cloud_model()
  let (_, settings) = update(dispatch, OpenSetup, cloud)
  let (_, creating) = update(dispatch, CloudAction(@cloud.Create), settings)
  let creating = submit_blank_cloud(creating)
  let creation = creating.cloud.creation.unwrap()
  let (_, back) = update(
    dispatch,
    OpenCloudConversation(account="fixture-user", session="cloud-a"),
    creating,
  )
  let (_, late) = update(
    dispatch,
    CloudAction(
      @cloud.Created(creating.cloud.epoch, creation.request, "late-cloud"),
    ),
    back,
  )
  assert_true(back.cloud_identity() == cloud.cloud_identity())
  assert_true(late.cloud_identity() == cloud.cloud_identity())
  assert_true(late.navigation.location == back.navigation.location)
  assert_eq(late.navigation.revision, back.navigation.revision)
  assert_true(late.cloud.sessions.any(item => item.id == "late-cloud"))
}

///|
test "Cloud sidebar orders conversations by recency and offers creation" {
  let channel = @interop.ChannelId::Local
  let root = channel.test_resource("/app-data/workspaces")
  let managed = channel.test_resource("/app-data/workspaces/old-chat")
  let cloud = integrated_cloud_model()
  let model = cloud.with_dev(dev => {
    ..dev.with_workspaces([managed]),
    chat_root: Some(Ok(root)),
    sessions: [
      {
        id: "local-a",
        title: Some("Older local"),
        workspace: managed,
        workspace_name: "Unnamed workspace",
        updated_at_ms: Some(200),
        model_settings: None,
        pull_requests: [],
      },
      {
        id: "local-b",
        title: Some("Newer local"),
        workspace: managed,
        workspace_name: "Unnamed workspace",
        updated_at_ms: Some(400),
        model_settings: None,
        pull_requests: [],
      },
    ],
  })
  let model = {
    ..model,
    cloud: {
      ..model.cloud,
      sessions: [
        {
          id: "cloud-a",
          title: Some("Older cloud"),
          updated_at: Some(100),
          location: Known(Standalone),
          github_resource: None,
          scheduled: false,
          pull_requests: [],
          generating: false,
          archived: false,
          approval: "ask",
          model: @deepseek.V4Flash,
          thinking: @protocol.ThinkingHigh,
        },
        {
          id: "cloud-b",
          title: Some("Newer cloud"),
          updated_at: Some(300),
          location: Known(Standalone),
          github_resource: None,
          scheduled: false,
          pull_requests: [],
          generating: false,
          archived: false,
          approval: "ask",
          model: @deepseek.V4Flash,
          thinking: @protocol.ThinkingHigh,
        },
      ],
    },
  }
  let sections = model.sidebar_component_input().sections
  let ids : Array[String] = []
  for section in sections {
    for entry in section.entries {
      for row in entry.conversations() {
        ids.push(row.id.conversation())
      }
    }
  }
  assert_eq(ids, ["cloud-b", "cloud-a"])
  assert_true(
    sections.any(section => {
      section.action
      is Some({ intent: UnifiedNewConversation, disabled: false, .. })
    }),
  )
}

///|
test "Cloud uses the existing composer and transcript without a host workspace" {
  let cloud = integrated_cloud_model()
  let model = {
    ..cloud,
    installed_skills: [
      {
        id: "host-skill",
        name: "Host skill",
        description: "",
        source: "local",
        registry: None,
        builtin: false,
        enabled: true,
      },
    ],
    composer_context_generation: 7,
    file_panel: { ..cloud.file_panel, request_epoch: 99, },
  }
  let input = model.composer_input()
  assert_true(
    input.identity.owner
    is @interop.Cloud(account="fixture-user", session="cloud-a"),
  )
  assert_true(input.file_index is @composer.FileIndexEmpty(epoch=99))
  assert_eq(input.root(), file_ctx(model).root())
  assert_true(input.root() is Some({ scheme: "openseek-cloud", .. }))
  assert_true(input.shell is @composer.ShellAvailable)
  assert_true(input.presentation.images_enabled)
  assert_eq(input.slash_commands.map(command => command.command), [
    "compact", "goal", "ultrareview", "simplify", "shrink", "dream", "feedback",
  ])
  assert_true(
    input.slash_commands == test_model().composer_input().slash_commands,
  )
  assert_true(input.installed_skills.is_empty())
  assert_true(model.transcript_slot() is Some(CloudTranscriptSlot(_)))
  assert_eq(model.selected_conversation_title(), "Cloud conversation")
  assert_true(model.quote_screen() is Some(ChatQuote))
  assert_true(input.quote_target() is Some(_))
  assert_true(input.presentation.context.is_empty())
  assert_true(input.presentation.status.is_empty())
  assert_true(
    input.presentation.primary_action is @composer.Send(available=true),
  )
  assert_true(!model.file_panel_visible() && !model.terminal_panel_visible())
}

///|
test "the device sign-in gate cannot hide a cached Cloud conversation or quote target" {
  let model = integrated_cloud_model()
  let model = {
    ..model,
    is_desktop: false,
    devices: [],
    console: { ..model.console, auth: AuthSignedOut, page_device: None, },
  }
  assert_true(model.is_console_gated())
  assert_true(model.transcript_slot() is Some(CloudTranscriptSlot(_)))
  assert_true(model.quote_screen() is Some(ChatQuote))
  assert_true(
    model.cloud_identity() ==
    Some(@interop.Cloud(account="fixture-user", session="cloud-a")),
  )
}

///|
test "same-account sign-out retires old composer actions, while the new entry can send" {
  let model = integrated_cloud_model()
  let old = model.composer_input().identity
  let (_, out) = update(test_dispatch(), RemoteDisconnectClicked, model)
  let (_, connecting) = update(test_dispatch(), RemoteConnectClicked, out)
  let epoch = connecting.cloud.epoch + 1
  let (_, signed_in) = update(
    test_dispatch(),
    AccountLoaded(
      connecting.account_epoch,
      Ok(
        Some({
          token: "ts_new",
          user: { user_id: "fixture-user", login: "octocat", avatar_url: "", },
        }),
      ),
    ),
    connecting,
  )
  let (_, signed_in) = update(
    test_dispatch(),
    CloudAction(
      @cloud.Listed(
        epoch,
        signed_in.cloud.list_request,
        model.cloud.sessions,
        projects=[],
        allow_shell=Some(false),
        etag=None,
        at_ms=0.0,
      ),
    ),
    signed_in,
  )
  let (_, opened) = update(
    test_dispatch(),
    OpenCloudConversation(account="fixture-user", session="cloud-a"),
    signed_in,
  )
  let request = opened.cloud.conversations.get("cloud-a").unwrap().request
  let (_, loaded) = update(
    test_dispatch(),
    CloudAction(
      @cloud.Loaded(epoch, "cloud-a", request, {
        prediction: None,
        session: {
          version: None,
          id: None,
          system_prompt: None,
          events: Some([]),
        },
        etag: None,
        offset: None,
        messages: [],
        generating: false,
      }),
    ),
    opened,
  )
  let draft : @composer.Draft = {
    task: "A question",
    images: [],
    mentions: [],
  }
  let (_, stale) = update(
    test_dispatch(),
    ComposerAction(@composer.DraftSubmitted(identity=old, draft~)),
    loaded,
  )
  assert_eq(stale.cloud.sequence, loaded.cloud.sequence)
  assert_false(stale.cloud.conversations.get("cloud-a").unwrap().sending)
  let loaded = loaded.with_cloud_baseline("cloud-a")
  let current = loaded.composer_input().identity
  let (_, sent) = update(
    test_dispatch(),
    ComposerAction(@composer.DraftSubmitted(identity=current, draft~)),
    loaded,
  )
  assert_true(sent.cloud.conversations.get("cloud-a").unwrap().sending)
}

///|
test "Cloud selection revokes a pending host snapshot's foreground intent" {
  let model = test_model().with_listed(["late-host"])
  let (_, loading) = update(
    test_dispatch(),
    OpenSession(Local, "late-host"),
    model,
  )
  let owner = loading.loading_conversation
  let prepared = { ..loading, cloud: integrated_cloud_model().cloud, }
  let (_, cloud) = update(
    test_dispatch(),
    OpenCloudConversation(account="fixture-user", session="cloud-a"),
    prepared,
  )
  assert_true(cloud.loading_conversation is None)
  if owner is Some(owner) &&
    cloud.find_conversation(owner.channel, owner.session) is Some(conversation) &&
    conversation.sync is Reloading(generation~, ..) {
    let (_, replied) = apply_session_snapshot(
      test_dispatch(),
      owner.channel,
      cloud,
      owner.session,
      [],
      1,
      None,
      [],
      [],
      generation,
      true,
      None,
    )
    assert_true(replied.cloud_identity() == cloud.cloud_identity())
    assert_true(
      replied.find_conversation(owner.channel, owner.session) is Some(_),
    )
  } else {
    fail("the fixture must have a pending host snapshot")
  }
}

///|
test "notification navigation prevents a pending Cloud creation from stealing focus" {
  let model = {
    ..running_model(),
    cloud: integrated_cloud_model().cloud,
    account: integrated_cloud_model().account,
  }
  let (_, creating) = update(test_dispatch(), CloudAction(@cloud.Create), model)
  let creating = submit_blank_cloud(creating)
  let request = creating.cloud.sequence
  let (_, opened) = update(
    test_dispatch(),
    NotificationClicked(run_id="r7"),
    creating,
  )
  assert_true(
    opened.chat_navigation_generation > creating.chat_navigation_generation,
  )
  let (_, completed) = update(
    test_dispatch(),
    CloudAction(@cloud.Created(3, request, "new-cloud")),
    opened,
  )
  assert_true(
    completed.cloud.sessions.any(session => session.id == "new-cloud"),
  )
  assert_true(completed.cloud_identity() is None)
  assert_eq(completed.active_session, "desktop-test")
}

///|
test "remote toggle preserves Cloud while account sign-out clears it" {
  let model = {
    ..integrated_cloud_model(),
    remote_access: Some({
      connected: true,
      managed_by_env: false,
      device_url: Some("https://moonbit365.com/console/?device=fixture"),
    }),
  }
  let (_, disconnected) = update(test_dispatch(), RemoteAccessSet(false), model)
  assert_true(disconnected.cloud == model.cloud)
  assert_true(disconnected.selected_conversation == model.selected_conversation)
  let (_, signed_out) = update(test_dispatch(), RemoteDisconnectClicked, model)
  assert_true(signed_out.account is None)
  assert_true(signed_out.remote_access == model.remote_access)
  assert_true(signed_out.account_controls.connecting)
}

///|
test "Local setup does not interrupt Cloud selection or background settings" {
  let host_identity = test_model().composer_input().identity
  let model = integrated_cloud_model()
  assert_true(model.conversation_for_composer_action(host_identity) is Some(_))
  let (_, opened) = update(
    test_dispatch(),
    ComposerAction(@composer.ApiSetupRequested(identity=host_identity)),
    model,
  )
  assert_false(opened.api_setup.is_open())
  let (_, settled) = update_dev(
    test_dispatch(),
    HostSettingsLoaded(
      host_settings(provider="deepseek"),
      connection_generation=None,
    ),
    { ..model, api_setup: Open, },
  )
  assert_false(settled.api_setup.is_open())
  assert_true(
    settled.composer_input().presentation.primary_action
    is @composer.Send(available=true),
  )
}

///|
test "a delayed Host approval action is ignored once Cloud is selected" {
  let pending_conv = fold_engine(
    running_conversation(),
    ApprovalRequested(
      id="ap-1",
      tool_name="mbtx",
      detail="run this snippet",
      body=None,
    ),
  )
  let base = integrated_cloud_model()
  let host = {
    ..base.replace_conversation(pending_conv),
    selected_conversation: None,
  }
  let host_identity = host.composer_input().identity
  let (_, on_cloud) = update(
    test_dispatch(),
    OpenCloudConversation(account="fixture-user", session="cloud-a"),
    host,
  )
  assert_true(on_cloud.cloud_selected())
  let (_, after) = update(
    test_dispatch(),
    ComposerAction(
      @composer.ApprovalAnswered(
        identity=host_identity,
        id="approval-1",
        allow=true,
      ),
    ),
    on_cloud,
  )
  guard after.find_conversation(Local, "desktop-test") is Some(conv) &&
    conv.pending_approval is Some(pending) else {
    fail("expected Host conversation to keep its pending approval")
  }
  assert_false(pending.answered)
}

///|
test "Cloud suppression does not dismiss Work API setup" {
  let model = integrated_cloud_model()
  let (_, work) = update(
    test_dispatch(),
    OpenSession(Local, "desktop-test"),
    model,
  )
  let work = work.settle_api_setup()
  assert_true(work.api_setup.is_open())
  let (_, cloud) = update(
    test_dispatch(),
    OpenCloudConversation(account="fixture-user", session="cloud-a"),
    work,
  )
  assert_true(cloud.api_setup is Armed)
  let (_, returned) = update(
    test_dispatch(),
    OpenSession(Local, "desktop-test"),
    cloud,
  )
  assert_true(returned.settle_api_setup().api_setup.is_open())
  let (_, dismissed) = update(test_dispatch(), DismissApiSetup, work)
  let (_, cloud) = update(
    test_dispatch(),
    OpenCloudConversation(account="fixture-user", session="cloud-a"),
    dismissed,
  )
  let (_, returned) = update(
    test_dispatch(),
    OpenSession(Local, "desktop-test"),
    cloud,
  )
  assert_false(returned.settle_api_setup().api_setup.is_open())
}

///|
test "project New chat replaces Cloud selection before the host rotation arrives" {
  let model = integrated_cloud_model()
  let project = @interop.ChannelId::Local.test_project()
  let (_, navigating) = update(
    test_dispatch(),
    NewChatIn(Local, Some(project)),
    model,
  )
  assert_true(navigating.cloud_identity() is None)
  let (_, rotated) = update(
    test_dispatch(),
    SessionRotated({ channel: Local, session: "fresh-work", }),
    navigating,
  )
  assert_eq(rotated.active_session, "fresh-work")
  assert_true(rotated.active_conversation() is Some(_))
}

///|
test "late Cloud creation cannot replace a project New chat" {
  let model = integrated_cloud_model()
  let (_, creating) = update(test_dispatch(), CloudAction(@cloud.Create), model)
  let creating = submit_blank_cloud(creating)
  let creation = creating.cloud.creation.unwrap()
  let (_, navigating) = update(
    test_dispatch(),
    NewChatIn(Local, Some(@interop.ChannelId::Local.test_project())),
    creating,
  )
  let (_, rotated) = update(
    test_dispatch(),
    SessionRotated({ channel: Local, session: "new-work", }),
    navigating,
  )
  let (_, settled) = update(
    test_dispatch(),
    CloudAction(
      @cloud.Created(creating.cloud.epoch, creation.request, "late-cloud"),
    ),
    rotated,
  )
  assert_true(settled.cloud_identity() is None)
  assert_eq(settled.active_session, "new-work")
  assert_true(settled.cloud.sessions.any(item => item.id == "late-cloud"))
}

///|
test "the new-chat shortcut follows the visible conversation" {
  let model = integrated_cloud_model()
  let (_, cloud) = update(test_dispatch(), NewChatRequested, model)
  assert_true(cloud.cloud.creation is Some(_))
  let (_, work) = update(
    test_dispatch(),
    OpenSession(Local, "desktop-test"),
    model,
  )
  let (_, navigating) = update(test_dispatch(), NewChatRequested, work)
  let (_, rotated) = update(
    test_dispatch(),
    SessionRotated({ channel: Local, session: "shortcut-work", }),
    navigating,
  )
  assert_true(rotated.cloud.creation is None)
  assert_eq(rotated.active_session, "shortcut-work")
  assert_true(rotated.active_conversation() is Some(_))
  for message in [OpenSetup, OpenSkills, OpenSchedules] {
    let (_, covered) = update(test_dispatch(), message, model)
    let (_, created) = update(test_dispatch(), NewChatRequested, covered)
    assert_true(created.cloud.creation is Some(_))
    let (_, covered) = update(test_dispatch(), message, work)
    let (_, created) = update(test_dispatch(), NewChatRequested, covered)
    assert_true(created.cloud.creation is None)
  }
}

///|
test "managed local Chats start Cloud even when browsing Work" {
  let channel = @interop.ChannelId::Local
  let root = channel.test_resource("/app-data/workspaces")
  let managed = channel.test_resource("/app-data/workspaces/old-chat")
  let model = integrated_cloud_model().with_dev(dev => {
    ..dev.with_workspaces([managed]),
    active_store: Some(managed),
    chat_root: Some(Ok(root)),
  })
  let model = model.replace_conversation({
    ..model.find_conversation(channel, "desktop-test").unwrap(),
    checkout: project_checkout(managed),
  })
  let model = model.activate(channel, "desktop-test", managed)
  let (_, created) = update(test_dispatch(), NewChatRequested, model)
  assert_true(created.cloud.creation is Some(_))
  for message in [OpenSetup, OpenSkills, OpenSchedules] {
    let (_, covered) = update(test_dispatch(), message, model)
    let (_, created) = update(test_dispatch(), NewChatRequested, covered)
    assert_true(created.cloud.creation is Some(_))
  }
}

///|
test "only an accepted current Cloud Quick Open pick opens its file" {
  let dispatch = test_dispatch()
  let (_, cloud) = update(
    dispatch,
    QuickOpenOpen(@quick_open.Files),
    integrated_cloud_model(),
  )
  guard cloud.quick_open is Some(session) else { fail("expected Quick Open") }
  let seq = session.request.seq
  let pick = QuickOpenAccepted(seq~, root=cloud.ready_workspace_root(), target={
    path: "a.mbt",
    range: None,
  })
  let editor_open = EditorOpen::new()
  let (_, opened) = update_msg(dispatch, pick, cloud, editor_open~)
  assert_eq(opened.active_workspace_file(), Some(Relative("a.mbt")))
  assert_true(editor_open.matches_active_file(opened))
  let (_, dismissed) = update(dispatch, QuickOpenDismissed(seq~), cloud)
  let stale_open = EditorOpen::new()
  let (_, stale) = update_msg(dispatch, pick, dismissed, editor_open=stale_open)
  assert_true(stale_open.target is None)
  assert_false(stale.right_panel_open)
}

///|
test "Cloud chat list refreshes on foreground return with timestamp cooldown and deletion safety" {
  let dispatch = test_dispatch()
  let model = { ..integrated_cloud_model(), window_focused: true, }
  let initial_request = model.cloud.list_request
  // Staying focused (e.g. clicks or focusin inside the window) never refreshes.
  let (_, still_focused) = update(
    dispatch,
    WindowFocusChanged(true, at_ms=1_000.0),
    model,
  )
  assert_eq(still_focused.cloud.list_request, initial_request)
  assert_true(still_focused.cloud.list_status is Idle)
  // Returning from blur triggers one foreground refresh without showing the
  // error placeholder.
  let (_, blurred) = update(
    dispatch,
    WindowFocusChanged(false, at_ms=2_000.0),
    model,
  )
  let (_, returned) = update(
    dispatch,
    WindowFocusChanged(true, at_ms=3_000.0),
    blurred,
  )
  assert_true(returned.cloud.list_request > initial_request)
  assert_true(returned.cloud.list_status is ForegroundRefreshing)
  let chats = returned.sidebar_component_input().sections[0]
  assert_false(
    chats.entries.any(entry => {
      entry is @section.Placeholder({ id: "cloud-list-status", .. })
    }),
  )
  // Once settled, elapsed timestamps within 5s suppress bounces while >= 5s
  // resumes immediately even without any timer callback firing in between.
  let settled_request = returned.cloud.list_request
  let (_, settled) = update(
    dispatch,
    CloudAction(
      @cloud.Listed(
        returned.cloud.epoch,
        settled_request,
        returned.cloud.sessions,
        projects=[],
        allow_shell=Some(false),
        etag=None,
        at_ms=10_000.0,
      ),
    ),
    returned,
  )
  assert_true(settled.cloud.list_status is Idle)
  let (_, blurred_again) = update(
    dispatch,
    WindowFocusChanged(false, at_ms=11_000.0),
    settled,
  )
  let (_, bounced) = update(
    dispatch,
    WindowFocusChanged(true, at_ms=14_000.0),
    blurred_again,
  )
  assert_eq(bounced.cloud.list_request, settled_request)
  let (_, refreshed_after_cooldown) = update(
    dispatch,
    WindowFocusChanged(true, at_ms=15_000.0),
    blurred_again,
  )
  assert_true(refreshed_after_cooldown.cloud.list_request > settled_request)
  // Returning to the window while deleting the selected chat skips the
  // best-effort refresh so Deleted still opens a replacement draft cleanly.
  let (_, deleting) = update(
    dispatch,
    CloudAction(@cloud.Delete("cloud-a")),
    settled,
  )
  let delete_req = deleting.cloud.deletions["cloud-a"]
  let (_, blurred_delete) = update(
    dispatch,
    WindowFocusChanged(false, at_ms=20_000.0),
    deleting,
  )
  let (_, returned_delete) = update(
    dispatch,
    WindowFocusChanged(true, at_ms=26_000.0),
    blurred_delete,
  )
  assert_eq(returned_delete.cloud.list_request, deleting.cloud.list_request)
  let (_, deleted) = update(
    dispatch,
    CloudAction(
      @cloud.Deleted(returned_delete.cloud.epoch, "cloud-a", delete_req),
    ),
    returned_delete,
  )
  assert_true(deleted.cloud_draft_identity() is Some(_))
  // Browser page visibility return triggers the same foreground refresh once.
  let browser_model = { ..settled, is_desktop: false, }
  let (_, hidden) = update(
    dispatch,
    PageVisibilityChanged(hidden=true, at_ms=16_000.0),
    browser_model,
  )
  let (_, visible) = update(
    dispatch,
    PageVisibilityChanged(hidden=false, at_ms=16_500.0),
    hidden,
  )
  assert_true(visible.cloud.list_request > settled_request)
  let (_, visible_again) = update(
    dispatch,
    PageVisibilityChanged(hidden=false, at_ms=30_000.0),
    visible,
  )
  assert_true(visible_again == visible)
  // Opening /cloud parks a local draft; opening an existing chat and returning
  // to the foreground after cooldown must still refresh the catalog.
  let (_, with_draft) = update(dispatch, CloudAction(@cloud.Create), settled)
  let (_, reopened) = update(
    dispatch,
    OpenCloudConversation(account="fixture-user", session="cloud-a"),
    with_draft,
  )
  let (_, blurred_draft) = update(
    dispatch,
    WindowFocusChanged(false, at_ms=16_000.0),
    reopened,
  )
  let (_, returned_draft) = update(
    dispatch,
    WindowFocusChanged(true, at_ms=20_000.0),
    blurred_draft,
  )
  assert_true(returned_draft.cloud.list_request > settled_request)
  assert_true(returned_draft.cloud.list_status is ForegroundRefreshing)
  // Signed-out windows never trigger a Cloud refresh on focus return.
  let signed_out = { ..blurred, account: None, }
  let (_, signed_out_focused) = update(
    dispatch,
    WindowFocusChanged(true, at_ms=30_000.0),
    signed_out,
  )
  assert_eq(
    signed_out_focused.cloud.list_request,
    signed_out.cloud.list_request,
  )
}

///|
test "Cloud foreground Listed bounds PR lookups to newly visible session URLs" {
  let pr_old = "https://github.com/moonbitlang/openseek/pull/101"
  let pr_new = "https://github.com/moonbitlang/openseek/pull/102"
  let pr_restored = "https://github.com/moonbitlang/openseek/pull/103"
  let pr_fresh = "https://github.com/moonbitlang/openseek/pull/104"
  let existing_before : @cloud.Session = {
    id: "cloud-a",
    title: Some("Existing"),
    updated_at: None,
    location: Known(Standalone),
    github_resource: None,
    scheduled: false,
    pull_requests: [pr_old],
    generating: false,
    archived: false,
    approval: "review",
    model: V4Flash,
    thinking: ThinkingHigh,
  }
  let archived_before : @cloud.Session = {
    ..existing_before,
    id: "cloud-archived",
    pull_requests: [pr_restored],
    archived: true,
  }
  // Unchanged unresolved PR on an existing live session is not re-requested on
  // foreground return, preventing repeated GitHub POSTs for inaccessible PRs.
  assert_eq(
    cloud_listed_pr_urls(
      Some(existing_before),
      existing_before,
      foreground=true,
    ),
    [],
  )
  // A newly attached (or reattached) PR on an existing live session is passed
  // through to BatchLookup(force=false) so non-merged statuses revalidate.
  assert_eq(
    cloud_listed_pr_urls(
      Some(existing_before),
      { ..existing_before, pull_requests: [pr_old, pr_new], },
      foreground=true,
    ),
    [pr_new],
  )
  // Restored archived sessions and newly appearing sessions are passed to
  // BatchLookup(force=false) even if an older non-merged summary was cached.
  assert_eq(
    cloud_listed_pr_urls(
      Some(archived_before),
      { ..archived_before, archived: false, },
      foreground=true,
    ),
    [pr_restored],
  )
  assert_eq(
    cloud_listed_pr_urls(
      None,
      { ..existing_before, id: "cloud-fresh", pull_requests: [pr_fresh], },
      foreground=true,
    ),
    [pr_fresh],
  )
  // Archived sessions are skipped, while mandatory Listed still refreshes live PRs.
  assert_eq(
    cloud_listed_pr_urls(
      Some(archived_before),
      archived_before,
      foreground=false,
    ),
    [],
  )
  assert_eq(
    cloud_listed_pr_urls(
      Some(existing_before),
      existing_before,
      foreground=false,
    ),
    [pr_old],
  )
}

///|
test "Cloud ListUnchanged settles mandatory and foreground refreshes while preserving PR rows" {
  let dispatch = test_dispatch()
  let pr_url = "https://github.com/moonbitlang/openseek/pull/410"
  let base = integrated_cloud_model()
  let sessions = base.cloud.sessions.map(session => {
    ..session,
    pull_requests: [pr_url],
  })
  let model = { ..base, cloud: { ..base.cloud, sessions, }, }
  let (_, mandatory) = update(dispatch, CloudAction(@cloud.Refresh), model)
  assert_true(mandatory.cloud.list_status is Refreshing)
  let mandatory_unchanged = CloudAction(
    @cloud.ListUnchanged(
      mandatory.cloud.epoch,
      mandatory.cloud.list_request,
      projects=[],
      at_ms=1_000.0,
    ),
  )
  let (_, settled_mandatory) = update(dispatch, mandatory_unchanged, mandatory)
  let (_, settled_mandatory_again) = update(
    dispatch, mandatory_unchanged, mandatory,
  )
  assert_true(settled_mandatory == settled_mandatory_again)
  assert_true(settled_mandatory.cloud.list_status is Idle)
  assert_eq(settled_mandatory.cloud.list_listed_at_ms, Some(1_000.0))
  assert_true(settled_mandatory.cloud.sessions == sessions)
  let (_, foreground) = update(
    dispatch,
    CloudAction(@cloud.ForegroundRefresh(now_ms=10_000.0)),
    settled_mandatory,
  )
  assert_true(foreground.cloud.list_status is ForegroundRefreshing)
  let foreground_unchanged = CloudAction(
    @cloud.ListUnchanged(
      foreground.cloud.epoch,
      foreground.cloud.list_request,
      projects=[],
      at_ms=10_000.0,
    ),
  )
  let (_, settled_foreground) = update(
    dispatch, foreground_unchanged, foreground,
  )
  let (_, settled_foreground_again) = update(
    dispatch, foreground_unchanged, foreground,
  )
  assert_true(settled_foreground == settled_foreground_again)
  assert_true(settled_foreground.cloud.list_status is Idle)
  assert_eq(settled_foreground.cloud.list_listed_at_ms, Some(10_000.0))
  assert_true(settled_foreground.cloud.sessions == sessions)
}

///|
test "environment-managed remote access stays connected across desktop account logout" {
  let dispatch = test_dispatch()
  let env_status = RemoteAccess::from_status({
    connected: true,
    server_url: Some("https://relay.example"),
    managed_by_env: Some(true),
    user: Some({ login: "octocat", avatar_url: "", }),
    device: Some({
      id: "d_env",
      name: "Env Mac",
      url: "https://moonbit365.com/console/?device=d_env",
    }),
  })
  assert_true(env_status.connected)
  assert_true(env_status.managed_by_env)
  assert_eq(
    env_status.device_url,
    Some("https://moonbit365.com/console/?device=d_env"),
  )
  let model = { ..integrated_cloud_model(), remote_access: Some(env_status), }
  let (_, signed_out) = update(dispatch, RemoteDisconnectClicked, model)
  let (_, signed_out_again) = update(dispatch, RemoteDisconnectClicked, model)
  assert_true(signed_out == signed_out_again)
  assert_true(signed_out.account is None)
  assert_true(signed_out.cloud.user_id is None)
  assert_true(signed_out.selected_conversation is None)
  assert_true(signed_out.account_controls.connecting)
  assert_true(signed_out.remote_access == Some(env_status))
  assert_eq(signed_out.remote_access_error, None)
  let (_, settled) = update(
    dispatch,
    AccountLoaded(signed_out.account_epoch, Ok(None)),
    signed_out,
  )
  assert_true(settled.account is None)
  assert_false(settled.account_controls.connecting)
  assert_true(settled.remote_access == Some(env_status))
  assert_eq(settled.remote_access_error, None)
}

///|
test "navigation retires the GitHub picker during lookup, import success or failure" {
  let dispatch = test_dispatch()
  let cloud = integrated_cloud_model()
  let (_, draft) = update(dispatch, CloudAction(@cloud.Create), cloud)
  let picker = { ..GithubPicker::fresh(draft, None), native_open: true, }
  let project : @protocol.GithubImportReply = Project({
    id: ProjectId("core"),
    name: "example/core",
  })
  for
    (request, result) in [
      (@protocol.GithubImportRequest::Branches("example/core", 1), Ok(project)),
      (@protocol.Import("example/core", "dev"), Ok(project)),
      (@protocol.Import("example/core", "dev"), Err(@cloud_client.Unreachable)),
    ] {
    let (_, waiting) = picker.load(request, dispatch, draft)
    let (_, back) = update(
      dispatch,
      NotificationLinkOpened("/cloud/session/cloud-a"),
      waiting,
    )
    assert_true(back.pending_project_adoption is None)
    let (_, after) = update(
      dispatch,
      GithubImport(Received(picker.context, request, result)),
      back,
    )
    assert_true(after.cloud_identity() == cloud.cloud_identity())
    assert_true(after.pending_project_adoption is None)
    assert_true(after.github_import is None)
    if result is Err(_) {
      assert_eq(after.notifications.length(), back.notifications.length() + 1)
    }
  }
}
