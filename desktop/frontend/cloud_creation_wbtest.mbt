///|
fn submit_blank_cloud(model : Model) -> Model {
  let (_, next) = update(
    test_dispatch(),
    ComposerAction(
      @composer.DraftSubmitted(identity=model.composer_input().identity, draft={
        task: "First Cloud message",
        images: [],
        mentions: [],
      }),
    ),
    model,
  )
  next
}

///|
test "new Cloud is an editable empty composer without a remote session" {
  let initial = integrated_cloud_model()
  let (_, settings) = update(test_dispatch(), OpenSetup, initial)
  let (_, blank) = update(test_dispatch(), CloudAction(@cloud.Create), settings)
  assert_true(blank.screen is Chat)
  assert_true(blank.cloud_selected())
  assert_true(blank.cloud_identity() is None)
  assert_eq(blank.cloud_title(), "New chat")
  assert_true(
    blank.cloud.creation is Some(_) && !blank.cloud.creating_session(),
  )
  assert_true(blank.cloud.sessions == initial.cloud.sessions)
  assert_true(blank.chat_column() is CloudTranscript(..))
  assert_true(blank.cloud_conversation() is None)
  assert_false(blank.composer_input().presentation.disabled)
  assert_eq(
    blank.composer_input().slash_commands.map(command => command.command),
    [
      "compact", "goal", "ultrareview", "simplify", "shrink", "dream", "feedback",
    ],
  )
  assert_true(
    blank.composer_input().presentation.primary_action
    is @composer.Send(available=true),
  )
  let (_, repeated) = update(test_dispatch(), CloudAction(@cloud.Create), blank)
  assert_true(
    repeated.cloud.creation.unwrap().id == blank.cloud.creation.unwrap().id,
  )
  assert_true(repeated.cloud.sessions == initial.cloud.sessions)
}

///|
test "first Cloud submit creates once and sends its snapshot after creation" {
  let (_, blank) = update(
    test_dispatch(),
    CloudAction(@cloud.Create),
    integrated_cloud_model(),
  )
  let sending = submit_blank_cloud(blank)
  let request = sending.cloud.creation.unwrap().request
  assert_false(sending.composer_input().presentation.disabled)
  assert_true(sending.cloud.creating_session())
  assert_true(submit_blank_cloud(sending).cloud == sending.cloud)
  let (_, repeated) = update(
    test_dispatch(),
    CloudAction(@cloud.Create),
    sending,
  )
  assert_eq(repeated.cloud.creation.unwrap().request, request)
  let (_, created) = update(
    test_dispatch(),
    CloudAction(@cloud.Created(3, request, "new-cloud")),
    repeated,
  )
  assert_true(
    created.cloud_identity()
    is Some(@interop.Cloud(account="fixture-user", session="new-cloud")),
  )
  let conversation = created.cloud.conversations["new-cloud"]
  assert_false(conversation.sending)
  assert_false(conversation.loading)
  assert_true(
    conversation.outgoing is Some({ input: @cloud.Prompt(content~, ..), .. }) &&
    content.text() == "First Cloud message",
  )
  assert_true(
    created.composer_entry_changes.contains(
      @composer.Move(
        from=blank.composer_input().identity.owner,
        to=created.composer_input().identity.owner,
      ),
    ),
  )
  let (_, late) = update(
    test_dispatch(),
    CloudAction(@cloud.Created(3, request, "duplicate")),
    created,
  )
  assert_false(late.cloud.sessions.any(item => item.id == "duplicate"))
  let (_, back) = update(
    test_dispatch(),
    OpenCloudConversation(account="fixture-user", session="cloud-a"),
    created,
  )
  assert_true(
    back.cloud_identity() is Some(@interop.Cloud(session="cloud-a", ..)),
  )
}

///|
test "failed Cloud creation retains the composer owner and retries only on submit" {
  let (_, blank) = update(
    test_dispatch(),
    CloudAction(@cloud.Create),
    integrated_cloud_model(),
  )
  let pending = submit_blank_cloud(blank)
  let request = pending.cloud.creation.unwrap().request
  let (_, failed) = update(
    test_dispatch(),
    CloudAction(@cloud.CreateFailed(3, request, Http(503))),
    pending,
  )
  assert_true(
    failed.cloud.creation is Some(_) && !failed.cloud.creating_session(),
  )
  let id = failed.cloud.creation.unwrap().id
  assert_true(failed.cloud.notice is None)
  assert_true(failed.cloud.conversations[id].notice is Some(_))
  assert_true(
    failed.composer_input().identity == blank.composer_input().identity,
  )
  assert_false(failed.composer_input().presentation.disabled)
  assert_true(failed.chat_column() is CloudTranscript(..))
  assert_true(failed.cloud.sessions == blank.cloud.sessions)
  let retried = submit_blank_cloud(failed)
  assert_true(retried.cloud.creation.unwrap().request > request)
  assert_true(retried.cloud.conversations[id].notice is None)
  assert_true(
    retried.composer_input().identity == blank.composer_input().identity,
  )
  let (_, stale) = update(
    test_dispatch(),
    CloudAction(@cloud.Created(3, request, "stale")),
    retried,
  )
  assert_true(stale.cloud == retried.cloud)
}

///|
test "signed-out Cloud New stays disabled and sign-in does not resume creation" {
  let initial = integrated_cloud_model()
  let model = { ..initial, account: None, cloud: @cloud.State::empty(), }
  assert_true(
    model
    .chat_sidebar_sections()
    .any(section => {
      section.action
      is Some({ intent: NewCloudConversation, disabled: true, .. })
    }),
  )
  let (_, ignored) = update(test_dispatch(), CloudAction(@cloud.Create), model)
  assert_false(ignored.account_controls.connecting)
  assert_true(ignored.cloud == model.cloud)
  let (_, login) = update(test_dispatch(), RemoteConnectClicked, ignored)
  let (_, signed_in) = update(
    test_dispatch(),
    AccountLoaded(login.account_epoch, Ok(initial.account)),
    login,
  )
  assert_true(signed_in.cloud.creation is None)
  assert_true(signed_in.cloud.sessions.is_empty())
}

///|
test "Cloud blank selection survives a trip to Work and Settings" {
  let initial = integrated_cloud_model().with_active_project(
    Some(@interop.ChannelId::Local.test_project()),
  )
  let (_, blank) = update(test_dispatch(), CloudAction(@cloud.Create), initial)
  assert_true(blank.sidebar_mode is ChatMode)
  let identity = blank.composer_input().identity.owner
  let (_, work) = update(test_dispatch(), SidebarModeSelected(WorkMode), blank)
  assert_true(work.sidebar_mode is WorkMode)
  assert_false(work.cloud_selected())
  let (_, browsed) = update(
    test_dispatch(),
    SidebarModeSelected(ChatMode),
    work,
  )
  assert_true(browsed.cloud_selected())
  assert_true(browsed.active_conversation() is None)
  assert_eq(browsed.composer_input().identity.owner, identity)
  let (_, repeated) = update(test_dispatch(), NewChatRequested, browsed)
  assert_true(repeated.cloud_selected())
  assert_eq(repeated.composer_input().identity.owner, identity)
  let (_, settings) = update(test_dispatch(), OpenSetup, browsed)
  let (_, back) = update(test_dispatch(), CloseSettings, settings)
  assert_true(back.screen is Chat && back.cloud_selected())
  assert_eq(back.composer_input().identity.owner, identity)
  let (_, repeated) = update(test_dispatch(), NewChatRequested, settings)
  assert_true(repeated.screen is Chat && repeated.cloud_selected())
  assert_eq(repeated.composer_input().identity.owner, identity)
  assert_true(
    repeated.cloud.creation is Some(_) && !repeated.cloud.creating_session(),
  )
}

///|
test "Cloud creation behind Settings promotes its navigation without leaving Settings" {
  let (_, blank) = update(
    test_dispatch(),
    CloudAction(@cloud.Create),
    integrated_cloud_model(),
  )
  let pending = submit_blank_cloud(blank)
  assert_true(pending.cloud.creating_session())
  let (_, settings) = update(test_dispatch(), OpenSetup, pending)
  let (_, created) = update(
    test_dispatch(),
    CloudAction(
      @cloud.Created(3, pending.cloud.creation.unwrap().request, "new-cloud"),
    ),
    settings,
  )
  assert_true(created.settings_open && created.settings_section is General)
  let (_, back) = update(test_dispatch(), CloseSettings, created)
  assert_true(
    back.cloud_identity() is Some(@interop.Cloud(session="new-cloud", ..)),
  )
  assert_true(back.cloud_conversation() is Some({ outgoing: Some(_), .. }))
}

///|
test "account changes retire the Cloud blank selection and its composer" {
  let (_, blank) = update(
    test_dispatch(),
    CloudAction(@cloud.Create),
    integrated_cloud_model(),
  )
  for account in [None, Some("other-user")] {
    let (_, changed) = update(
      test_dispatch(),
      CloudAction(@cloud.AccountChanged(account)),
      blank,
    )
    assert_true(changed.selected_conversation is None)
    assert_true(changed.cloud.creation is None)
    assert_true(
      changed.composer_entry_changes.contains(
        @composer.Retire(blank.composer_input().identity.owner),
      ),
    )
    assert_false(
      changed.accepts_composer_action(blank.composer_input().identity),
    )
  }
}

///|
test "Cloud composer stays editable while creating a session and sending turns" {
  let (_, blank) = update(
    test_dispatch(),
    CloudAction(@cloud.Create),
    integrated_cloud_model(),
  )
  assert_false(blank.composer_input().presentation.disabled)
  let creating = submit_blank_cloud(blank)
  assert_false(creating.composer_input().presentation.disabled)
  let request = creating.cloud.creation.unwrap().request
  let (_, created) = update(
    test_dispatch(),
    CloudAction(@cloud.Created(3, request, "new-cloud")),
    creating,
  )
  assert_false(created.composer_input().presentation.disabled)
  let disconnected = {
    ..created,
    cloud: created.cloud.replace("new-cloud", {
      ..created.cloud.conversations["new-cloud"],
      watch_status: Disconnected,
    }),
  }
  assert_false(disconnected.composer_input().presentation.disabled)

  let existing = integrated_cloud_model()
  assert_false(existing.composer_input().presentation.disabled)
  let (_, starting) = update(
    test_dispatch(),
    ComposerAction(
      @composer.DraftSubmitted(identity=existing.composer_input().identity, draft={
        task: "Follow-up Cloud turn",
        images: [],
        mentions: [],
      }),
    ),
    existing,
  )
  assert_true(starting.cloud_display_status() is Some(Running))
  assert_false(starting.composer_input().presentation.disabled)
  let send_request = starting.cloud.conversations["cloud-a"].send_request
  let (_, failed) = update(
    test_dispatch(),
    CloudAction(@cloud.SendFailed(3, "cloud-a", send_request, Http(503))),
    starting,
  )
  assert_false(failed.composer_input().presentation.disabled)
  let (_, admitted) = update(
    test_dispatch(),
    CloudAction(
      @cloud.StreamEvent(
        3,
        "cloud-a",
        starting.cloud.conversations["cloud-a"].request,
        {
          session_id: "cloud-a",
          task_id: "task-2",
          seq: 1,
          kind: "task_started",
          data: {},
        },
      ),
    ),
    starting,
  )
  assert_false(admitted.composer_input().presentation.disabled)
}

///|
test "new Cloud draft from an existing session projects to /cloud and promotes on creation" {
  let dispatch = test_dispatch()
  let initial = {
    ..integrated_cloud_model(),
    is_desktop: false,
    devices: [],
    console: { ..integrated_cloud_model().console, page_device: None, },
  }
  assert_true(
    initial.navigation.location
    is Some({ target: CloudSession(session="cloud-a", ..), .. }),
  )
  let (_, blank) = update(dispatch, CloudAction(@cloud.Create), initial)
  let (_, blank_again) = update(dispatch, CloudAction(@cloud.Create), initial)
  assert_true(blank.navigation == blank_again.navigation)
  assert_true(
    blank.navigation.location is Some({ device: None, target: Cloud, }),
  )
  assert_eq(blank.navigation.location.unwrap().path(), Some("/cloud"))
  assert_true(blank.navigation.phase is Active)
  assert_true(blank.cloud_draft_identity() is Some(_))
  // Leaving /cloud and returning via browser navigation reuses the live draft.
  let (_, reopened) = update(
    dispatch,
    OpenCloudConversation(account="fixture-user", session="cloud-a"),
    blank,
  )
  let (_, back) = update(
    dispatch,
    Navigation(Browser({ path: "/cloud", })),
    reopened,
  )
  assert_true(
    back.navigation.location is Some({ device: None, target: Cloud, }),
  )
  assert_true(back.navigation.phase is Active)
  assert_true(back.cloud_draft_identity() == blank.cloud_draft_identity())
  // Sending from /cloud promotes the location in place to the created session.
  let sending = submit_blank_cloud(back)
  let request = sending.cloud.creation.unwrap().request
  let (_, created) = update(
    dispatch,
    CloudAction(@cloud.Created(3, request, "new-cloud")),
    sending,
  )
  assert_true(
    created.navigation.location
    is Some(
      {
        device: None,
        target: CloudSession(account=Some("fixture-user"), session="new-cloud"),
      },
    ),
  )
  assert_true(created.navigation.phase is Active)
  assert_eq(created.navigation.revision, sending.navigation.revision)
}

///|
test "stale CloudDraft URL recovers to /cloud instead of Missing" {
  let dispatch = test_dispatch()
  let base = integrated_cloud_model()
  let web_signed_in = {
    ..base,
    is_desktop: false,
    devices: [],
    console: { ..base.console, page_device: None, },
    selected_conversation: None,
    navigation: AppNavigation::empty(),
  }
  // Reloading /cloud/draft/<id> while signed in with no in-memory draft falls
  // back to /cloud and creates a fresh draft instead of showing Missing.
  let snapshot : @navigation_browser.Snapshot = {
    path: "/cloud/draft/draft%3A2",
  }
  let (_, recovered) = update(
    dispatch,
    Navigation(Browser(snapshot)),
    web_signed_in,
  )
  let (_, repeated) = update(
    dispatch,
    Navigation(Browser(snapshot)),
    web_signed_in,
  )
  assert_true(recovered.navigation == repeated.navigation)
  assert_true(
    recovered.navigation.location is Some({ device: None, target: Cloud, }),
  )
  assert_true(recovered.navigation.phase is Active)
  assert_true(recovered.navigation_notice() is None)
  assert_true(recovered.cloud_draft_identity() is Some(_))
  // Reloading /cloud/draft/<id> before authentication completes also normalizes
  // to /cloud so subsequent sign-in activates a fresh Cloud draft cleanly.
  let web_signed_out = {
    ..web_signed_in,
    account: None,
    cloud: @cloud.State::empty(),
  }
  let (_, pre_login) = update(
    dispatch,
    Navigation(Browser(snapshot)),
    web_signed_out,
  )
  assert_true(
    pre_login.navigation.location is Some({ device: None, target: Cloud, }),
  )
  assert_true(pre_login.navigation.phase is Active)
  let (_, after_login) = update(
    dispatch,
    AccountLoaded(pre_login.account_epoch, Ok(base.account)),
    pre_login,
  )
  assert_true(
    after_login.navigation.location is Some({ device: None, target: Cloud, }),
  )
  assert_true(after_login.navigation.phase is Active)
  assert_true(after_login.cloud_draft_identity() is Some(_))
  // A live matching in-memory CloudDraft still activates directly.
  let (_, live_draft) = update(dispatch, CloudAction(@cloud.Create), base)
  let live_id = live_draft.cloud.creation.unwrap().id
  let (_, activated) = activate_navigation(dispatch, {
    ..live_draft,
    selected_conversation: None,
    navigation: {
      ..live_draft.navigation,
      location: Some({
        device: None,
        target: CloudDraft(account=Some("fixture-user"), id=live_id),
      }),
      phase: Waiting,
    },
  })
  assert_true(activated.navigation.phase is Active)
  assert_true(
    activated.cloud_draft_identity() == live_draft.cloud_draft_identity(),
  )
  // Another account's bound CloudDraft stays isolated as Missing.
  let other_account = {
    ..base,
    selected_conversation: None,
    account: Some({
      token: "ts_other",
      user: { user_id: "other-user", login: "other", avatar_url: "", },
    }),
    cloud: { ..@cloud.State::empty(), user_id: Some("other-user"), },
    navigation: {
      ..base.navigation,
      location: Some({
        device: None,
        target: CloudDraft(account=Some("fixture-user"), id="draft:2"),
      }),
      phase: Waiting,
    },
  }
  let (_, isolated) = activate_navigation(dispatch, other_account)
  assert_true(isolated.navigation.phase is Missing)
  assert_true(isolated.cloud_draft_identity() is None)
}
