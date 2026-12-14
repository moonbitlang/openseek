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
  assert_true(sending.composer_input().presentation.disabled)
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
test "Cloud composer stays disabled throughout Starting for first and subsequent turns" {
  // First message: creating session -> Created (outgoing) -> sending -> admitted / failed / disconnected.
  let (_, blank) = update(
    test_dispatch(),
    CloudAction(@cloud.Create),
    integrated_cloud_model(),
  )
  assert_false(blank.composer_input().presentation.disabled)
  let creating = submit_blank_cloud(blank)
  assert_true(creating.composer_input().presentation.disabled)
  let request = creating.cloud.creation.unwrap().request
  let (_, created) = update(
    test_dispatch(),
    CloudAction(@cloud.Created(3, request, "new-cloud")),
    creating,
  )
  assert_true(created.composer_input().presentation.disabled)
  // Fatal stream disconnect unlocks the composer so the draft is never trapped.
  let disconnected = {
    ..created,
    cloud: created.cloud.replace("new-cloud", {
      ..created.cloud.conversations["new-cloud"],
      watch_status: Disconnected,
    }),
  }
  assert_false(disconnected.composer_input().presentation.disabled)

  // Subsequent turn on an existing Cloud session: Starting locks, admission or failure unlocks.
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
  assert_true(starting.cloud_display_status() is Some(Starting))
  assert_true(starting.composer_input().presentation.disabled)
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
