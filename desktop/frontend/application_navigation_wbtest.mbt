///|
test "management dialogs preserve the work destination" {
  let dispatch = test_dispatch()
  let initial = { ..test_model(), is_desktop: true, }
  let (_, initial) = update(dispatch, ToggleSidebar, initial)
  let (_, settings) = update(dispatch, OpenSetup, initial)
  let (_, skills) = update(dispatch, OpenSkills, settings)
  assert_true(settings.settings_open && settings.settings_section is General)
  assert_true(skills.skills_dialog_open)
  assert_true(skills.navigation == initial.navigation)
  let (_, conversation) = update(dispatch, CloseSkills, skills)
  assert_true(conversation.screen is Chat)
  assert_false(conversation.sidebar_tool_dialog_open())
  assert_eq(conversation.active_session, "desktop-test")
  let (_, home) = apply_browser_navigation(
    dispatch,
    { path: "/cloud", },
    initial,
  )
  let (_, rotated) = update(
    dispatch,
    SessionRotated({ channel: Local, session: "desktop-test", }),
    home,
  )
  assert_true(rotated.cloud_selected() && rotated.cloud_identity() is None)
  assert_true(rotated.selected_conversation is None)
  let (_, rotated_again) = update(
    dispatch,
    SessionRotated({ channel: Local, session: "desktop-test", }),
    home,
  )
  assert_true(rotated.navigation == rotated_again.navigation)
  assert_true(home.selected_conversation is None)
}

///|
test "deep link waits for successful catalogs and does not confuse failure with absence" {
  let dispatch = test_dispatch()
  let model = {
    ..test_model(),
    navigation: {
      ..AppNavigation::empty(),
      location: Some({ device: Some("local"), target: Session("missing"), }),
      phase: Waiting,
    },
  }
  let (_, waiting) = activate_navigation(dispatch, model)
  assert_true(waiting.navigation.phase is Waiting)
  let (_, failed) = activate_navigation(dispatch, {
    ..model,
    navigation: {
      ..model.navigation,
      sessions: Some(Err("offline")),
      archived: Some(Ok(())),
    },
  })
  assert_true(failed.navigation.phase is Failed("offline"))
  let (_, missing) = activate_navigation(dispatch, {
    ..model,
    navigation: {
      ..model.navigation,
      sessions: Some(Ok(())),
      archived: Some(Ok(())),
    },
  })
  assert_true(missing.navigation.phase is Missing)
  let model = {
    ..model,
    navigation: { ..model.navigation, sessions: Some(Ok(())), },
  }
  let dev = model.dev()
  let failure = ArchivedFailed(
    message="Archive unavailable",
    connection_generation=dev.connection_generation,
    request_generation=dev.archived_request_generation,
  )
  let (_, failed) = update_dev(dispatch, failure, model)
  let (_, repeated) = update_dev(dispatch, failure, model)
  assert_true(failed.navigation.phase is Failed("Archive unavailable"))
  assert_true(failed.navigation == repeated.navigation)
  assert_true(failed.dev().archived == model.dev().archived)
  for
    stale in [
      ArchivedFailed(
        message="Old request",
        connection_generation=dev.connection_generation,
        request_generation=dev.archived_request_generation - 1,
      ),
      ArchivedFailed(
        message="Old connection",
        connection_generation=dev.connection_generation - 1,
        request_generation=dev.archived_request_generation,
      ),
    ] {
    let (_, ignored) = update_dev(dispatch, stale, model)
    assert_true(ignored.navigation == model.navigation)
  }
}

///|
test "returning to a cached conversation fences a slower foreground read" {
  let dispatch = test_dispatch()
  let base = { ..test_model().with_listed(["second"]), is_desktop: true, }
  let base = {
    ..base,
    conversations: base.conversations.map(conv => {
      ..conv,
      task: "Retained draft",
    }),
  }
  let (_, base) = update(dispatch, ToggleSidebar, base)
  let (_, reading) = update(dispatch, OpenSession(Local, "second"), base)
  let (_, back) = update(dispatch, OpenSession(Local, "desktop-test"), reading)
  assert_eq(back.active_session, "desktop-test")
  assert_true(back.loading_conversation is None)
  let (_, settled) = update_dev(
    dispatch,
    SessionLoaded(
      session="second",
      items=[],
      watermark=0,
      goal=None,
      user_submissions=[],
      goal_markers=[],
      prediction=None,
      generation=1,
    ),
    back,
  )
  assert_eq(settled.active_session, "desktop-test")
  assert_true(settled.navigation.location == back.navigation.location)
}

///|
test "background rotations do not replace an explicit management destination" {
  let dispatch = test_dispatch()
  let (_, settings) = update(dispatch, OpenSetup, {
    ..test_model(),
    is_desktop: true,
  })
  let (_, late) = update(
    dispatch,
    SessionRotated({ channel: Local, session: "late", }),
    settings,
  )
  assert_true(late.settings_open && late.settings_section is General)
}

///|
test "allocated drafts cannot overtake a newer navigation intent" {
  let dispatch = test_dispatch()
  let (_, settings) = update(dispatch, OpenSetup, {
    ..running_model(),
    is_desktop: true,
  })
  let (_, first) = update(dispatch, NewChat, settings)
  let first_revision = first.navigation.revision
  let (_, second) = update(dispatch, NewChat, first)
  let (_, stale) = update(
    dispatch,
    Navigation(
      SessionReady(
        { channel: Local, session: "stale", },
        revision=first_revision,
      ),
    ),
    second,
  )
  assert_true(stale.navigation == second.navigation)
  assert_true(stale.find_conversation(Local, "stale") is None)
}

///|
test "blank new entries gain a stable draft identity only after content" {
  let dispatch = test_dispatch()
  let (_, blank) = update(dispatch, ToggleSidebar, {
    ..test_model(),
    is_desktop: true,
  })
  assert_true(blank.navigation.location is Some({ target: ChatNew, .. }))
  let (_, duplicate) = update(dispatch, NewChat, blank)
  assert_true(duplicate.navigation == blank.navigation)
  assert_eq(duplicate.active_session, blank.active_session)
  let identity : @composer.Identity = {
    owner: @interop.Host({ channel: Local, session: blank.active_session, }),
    archive_generation: 0,
  }
  let action = ComposerAction(
    @composer.DraftPresenceChanged(identity~, present=true, cleared_source=None),
  )
  let (_, draft) = update(dispatch, action, blank)
  let (_, repeated) = update(dispatch, action, blank)
  assert_true(draft.navigation == repeated.navigation)
  assert_true(
    draft.navigation.location is Some({ target: ChatDraft("desktop-test"), .. }),
  )
  let (_, cleared) = update(
    dispatch,
    ComposerAction(
      @composer.DraftPresenceChanged(
        identity~,
        present=false,
        cleared_source=None,
      ),
    ),
    draft,
  )
  assert_true(cleared.navigation.location == draft.navigation.location)
  assert_true(
    cleared.active_conversation() is Some(conv) && !conv.worth_keeping(),
  )
  let (_, other) = update(
    dispatch,
    SessionRotated({ channel: Local, session: "other", }),
    cleared,
  )
  assert_true(other.find_conversation(Local, "desktop-test") is None)
}

///|
test "expired draft reuses existing workspace draft or opens a fresh new page" {
  let dispatch = test_dispatch()
  let expired : @routes.Location = {
    device: Some("local"),
    target: ChatDraft("expired"),
  }
  let with_existing = {
    ..test_model(),
    is_desktop: true,
    conversations: test_model().conversations.map(conv => {
      ..conv,
      task: "Keep existing input",
    }),
    navigation: {
      ..AppNavigation::empty(),
      location: Some(expired),
      phase: Waiting,
    },
  }
  let (_, reused) = activate_navigation(dispatch, with_existing)
  assert_true(reused.navigation.phase is Active)
  assert_true(
    reused.navigation.location
    is Some({ target: ChatDraft("desktop-test"), .. }),
  )
  assert_eq(reused.active_session, "desktop-test")
  let empty = {
    ..test_model(),
    is_desktop: true,
    conversations: [],
    active_session: "",
    navigation: {
      ..AppNavigation::empty(),
      location: Some(expired),
      phase: Waiting,
    },
  }
  let (_, pending) = activate_navigation(dispatch, empty)
  assert_true(pending.navigation.location is Some({ target: ChatNew, .. }))
  assert_true(pending.navigation.phase is PreparingNew)
  let (_, fresh) = update(
    dispatch,
    Navigation(
      SessionReady(
        { channel: Local, session: "fresh", },
        revision=pending.navigation.revision,
      ),
    ),
    pending,
  )
  assert_true(fresh.navigation.phase is Active)
  assert_true(fresh.navigation.location is Some({ target: ChatNew, .. }))
  assert_eq(fresh.active_session, "fresh")
  assert_true(fresh.host_selection() is Some({ session: "fresh", .. }))
  assert_true(fresh.active_conversation() is Some(conv) && conv.draft_empty())
}

///|
test "blank draft addressing does not turn an explicit visit into replacement" {
  let observed : NavigationObservation = {
    location: Some({ device: Some("local"), target: ChatDraft("draft"), }),
    user_visit: false,
    session_rotated: false,
    explicit: false,
    repeat_visit: false,
    retired: [],
    promotion: None,
    durable: [],
  }
  let navigation = {
    ..AppNavigation::empty(),
    location: Some({ device: Some("local"), target: ChatNew, }),
  }
  assert_true(observed.addresses_blank(navigation))
  assert_true(observed.addresses_blank(navigation))
  assert_false({ ..observed, user_visit: true, }.addresses_blank(navigation))
  assert_false(
    { ..observed, session_rotated: true, }.addresses_blank(navigation),
  )
}

///|
fn deletion_key(session : String) -> ArchiveRecordKey {
  { session, workspace: @interop.ChannelId::Local.test_project(), }
}

///|
/// A page showing `shown` from `record`'s store, with `sessions` live and
/// `archived` rows listed in the fixture project.
fn deletion_model(
  shown : String,
  record~ : ConversationRecord = LiveRecord,
  sessions~ : Array[String] = [],
  archived~ : Array[String] = [],
  desktop~ : Bool = false,
) -> Model raise {
  let location : @routes.Location = {
    device: Some("local"),
    target: Session(shown),
  }
  {
    ..test_model()
    .replace_conversation({
      ..empty_conversation(
        @interop.ChannelId::Local,
        shown,
        @interop.ChannelId::Local.test_project(),
      ),
      record,
    })
    .with_dev(dev => {
      ..dev,
      sessions: sessions.map(placed_archived_item),
      archived: archived.map(placed_archived_item),
    }),
    is_desktop: desktop,
    active_session: shown,
    navigation: {
      ..AppNavigation::empty(),
      location: Some(location),
      phase: Active,
    },
  }
}

///|
/// Click Delete on `key`'s row and confirm the dialog. A live row first gets
/// the host's answer about what goes with it.
fn confirm_host_delete(
  model : Model,
  key : ArchiveRecordKey,
  record~ : ConversationRecord = LiveRecord,
) -> Model {
  let dispatch = test_dispatch()
  let (_, asked) = update(
    dispatch,
    DeleteSession(@interop.ChannelId::Local, key, record),
    model,
  )
  let staged = if record is LiveRecord {
    update_dev(dispatch, DeleteChecked(key~, checkout=None), asked).1
  } else {
    asked
  }
  update(dispatch, ConfirmDeleteSession, staged).1
}

///|
/// The host's `session.changed` deletion of `key`.
fn announce_deletion(model : Model, key : ArchiveRecordKey) -> Model {
  update_dev(
    test_dispatch(),
    SessionsChanged(change="deleted", key~, fresh_session=Some("fresh")),
    model,
  ).1
}

///|
fn shows_new_draft(model : Model) -> Bool {
  model.navigation.location is Some({ target: ChatNew, .. }) &&
  model.navigation.phase is Active &&
  model.navigation_location() == model.navigation.location
}

///|
test "deleting the shown conversation from this page returns to a draft" {
  let dispatch = test_dispatch()
  let key = deletion_key("desktop-test")
  // The browser page and the desktop window share this navigation.
  for desktop in [false, true] {
    let live = deletion_model("desktop-test", sessions=[key.session], desktop~)
    let own = announce_deletion(confirm_host_delete(live, key), key)
    assert_true(shows_new_draft(own))
    assert_eq(own.active_session, "fresh")
    assert_true(own.active_conversation() is Some(conv) && conv.draft_empty())
  }
  // An archived delete is announced while the host commits it, usually
  // before its reply, which the announcement then makes stale.
  let archived = confirm_host_delete(
    deletion_model("desktop-test", record=ArchivedRecord, archived=[key.session]),
    key,
    record=ArchivedRecord,
  )
  let dev = archived.dev()
  let reply_at = request_generation => {
    ArchivedDeleted(
      key~,
      sessions=[key.session],
      items=[],
      connection_generation=dev.connection_generation,
      request_generation~,
      fresh_session="fresh",
    )
  }
  let reply = reply_at(dev.archived_request_generation)
  let announced = announce_deletion(archived, key)
  assert_true(shows_new_draft(announced))
  let (_, late) = update_dev(dispatch, reply, announced)
  assert_true(late.navigation == announced.navigation)
  // The reply can also arrive first.
  let (_, replied) = update_dev(dispatch, reply, archived)
  assert_true(shows_new_draft(replied))
  // A stale reply the update discards moves nothing.
  let stale = reply_at(dev.archived_request_generation - 1)
  assert_true(
    observe_navigation(on_home(stale), archived, archived).retired.is_empty(),
  )
}

///|
test "a deletion this page did not confirm keeps the unavailable target" {
  let dispatch = test_dispatch()
  let key = deletion_key("desktop-test")
  let base = deletion_model("desktop-test", sessions=[key.session])
  let kept = (model : Model) => {
    model.navigation.location == base.navigation.location
  }
  // Another client deletes it with no delete from this page, while this
  // page only asks what a delete would remove, or after this page's own
  // delete was refused.
  assert_true(kept(announce_deletion(base, key)))
  let (_, asked) = update(
    dispatch,
    DeleteSession(@interop.ChannelId::Local, key, LiveRecord),
    base,
  )
  assert_true(kept(announce_deletion(asked, key)))
  let (_, refused) = update_dev(
    dispatch,
    DeleteFailed("busy", deleting=Some(key)),
    confirm_host_delete(base, key),
  )
  assert_true(refused.deletes_in_flight.is_empty())
  assert_true(kept(announce_deletion(refused, key)))
  // The host deletes a family from one store only: a child archived apart
  // from its live parent is not part of the parent's delete.
  let parent = deletion_key("desktop-parent")
  let child = deletion_key("desktop-parent-sr-1")
  let apart = confirm_host_delete(
    deletion_model(
      child.session,
      record=ArchivedRecord,
      sessions=[parent.session],
      archived=[child.session],
    ),
    parent,
  )
  let elsewhere = announce_deletion(apart, child)
  assert_true(elsewhere.navigation.location == apart.navigation.location)
}

///|
test "each confirmed delete settles only itself" {
  let dispatch = test_dispatch()
  let key = deletion_key("desktop-test")
  let other = deletion_key("desktop-other")
  let base = deletion_model("desktop-test", sessions=[
    key.session,
    other.session,
  ])
  // A later click on another chat does not take over the confirmed delete.
  let (_, asked_other) = update(
    dispatch,
    DeleteSession(@interop.ChannelId::Local, other, LiveRecord),
    confirm_host_delete(base, key),
  )
  assert_true(shows_new_draft(announce_deletion(asked_other, key)))
  // Deleting the same chat twice: the first one's refusal ends only itself.
  let twice = confirm_host_delete(confirm_host_delete(base, key), key)
  assert_eq(twice.deletes_in_flight.length(), 2)
  let (_, refused) = update_dev(
    dispatch,
    DeleteFailed("busy", deleting=Some(key)),
    twice,
  )
  let own = announce_deletion(refused, key)
  assert_true(shows_new_draft(own))
  assert_true(own.deletes_in_flight.is_empty())
  // A delete the host stops ends that request and asks again.
  let (_, stopped) = update_dev(
    dispatch,
    DeleteStopped(key~, checkout={
      worktree: "wt-1",
      dirty_paths: [],
      dirty_path_count: 0,
    }),
    confirm_host_delete(base, key),
  )
  assert_true(stopped.deletes_in_flight.is_empty())
  assert_true(
    stopped.delete_confirm is Open(HostDelete({ key: k, .. })) && k == key,
  )
  // A refused check ends no delete and leaves the latest click's question
  // out, so its dialog still opens.
  let mut asked = base
  for clicked in [key, other, key] {
    asked = update(
        dispatch,
        DeleteSession(@interop.ChannelId::Local, clicked, LiveRecord),
        asked,
      ).1
  }
  let (_, late) = update_dev(
    dispatch,
    DeleteFailed("busy", deleting=None),
    asked,
  )
  let (_, staged) = update_dev(
    dispatch,
    DeleteChecked(key~, checkout=None),
    late,
  )
  assert_true(
    staged.delete_confirm is Open(HostDelete({ key: k, .. })) && k == key,
  )
}

///|
test "deleting a family from this page retires its shown descendant" {
  let dispatch = test_dispatch()
  let parent = deletion_key("desktop-parent")
  let child = deletion_key("desktop-parent-sr-1")
  // The child was opened from a transcript link before the catalog listed
  // it; the host still deletes it with its parent.
  let confirmed = confirm_host_delete(
    deletion_model(child.session, sessions=[parent.session]),
    parent,
  )
  // A catalog read can land after the host removed the records but before
  // it announces them, one descendant at a time before the parent.
  let dev = confirmed.dev()
  let (_, refreshed) = update_dev(
    dispatch,
    SessionsLoaded(
      [],
      connection_generation=dev.connection_generation,
      request_generation=dev.sessions_request_generation,
    ),
    confirmed,
  )
  let child_gone = announce_deletion(refreshed, child)
  assert_true(shows_new_draft(child_gone))
  let parent_gone = announce_deletion(child_gone, parent)
  assert_true(parent_gone.deletes_in_flight.is_empty())
  assert_true(parent_gone.navigation == child_gone.navigation)
  // Descent follows the `-sr-N` and `-sc-<token>` structure, not a textual
  // prefix.
  assert_true(
    is_family_descendant("desktop-parent-sc-0a1b2c3d-sr-1", "desktop-parent"),
  )
  assert_false(
    is_family_descendant("desktop-parent-sc-other", "desktop-parent"),
  )
  assert_true(
    is_family_descendant("desktop-parent-sr-1-sr-2", "desktop-parent"),
  )
  assert_false(
    is_family_descendant("desktop-parent-sr-other", "desktop-parent"),
  )
  assert_false(is_family_descendant("desktop-parent-copy", "desktop-parent"))
  assert_false(is_family_descendant("desktop-parent", "desktop-parent"))
}

///|
test "deleting a conversation from this page retires its shown side chat" {
  let parent = deletion_key("desktop-parent")
  let side_chat = deletion_key("desktop-parent-sc-0a1b2c3d")
  let confirmed = confirm_host_delete(
    deletion_model(side_chat.session, sessions=[
      parent.session,
      side_chat.session,
    ]),
    parent,
  )
  // The host deletes the side chat with its conversation: this page asked
  // for that, so it moves on to a new draft.
  let side_chat_gone = announce_deletion(confirmed, side_chat)
  assert_true(shows_new_draft(side_chat_gone))
  let parent_gone = announce_deletion(side_chat_gone, parent)
  assert_true(parent_gone.deletes_in_flight.is_empty())
}

///|
test "opening a settings entry preserves work navigation" {
  let model = { ..test_model(), is_desktop: true, }
  let (_, opened) = update(test_dispatch(), OpenSettingsAt(Engine), model)
  assert_true(opened.settings_open && opened.settings_section is Engine)
  assert_true(opened.screen == model.screen)
  assert_true(opened.navigation_location() == model.navigation_location())
}

///|
test "device-less data settings is a management dialog" {
  let model = test_model()
  let model = { ..model, console: { ..model.console, page_device: None, }, }
  let (_, opened) = update(test_dispatch(), OpenSettingsAt(Data), model)
  assert_true(opened.settings_open && opened.settings_section is Data)
  assert_true(opened.navigation_location() == model.navigation_location())
  let (_, closed) = update(test_dispatch(), CloseSettings, opened)
  assert_true(!closed.settings_open)
  assert_true(closed.screen == model.screen)
}

///|
test "per-workspace drafts reuse existing drafts, ignore racing rotations, and clear failed loads" {
  let dispatch = test_dispatch()
  let proj_a = @common.Uri::file("/project-a")
  let proj_b = @common.Uri::file("/project-b")
  let base = test_model()
  guard base.focused_device() is Some(dev) else { fail("no device") }
  let draft_a = {
    ..empty_conversation(Local, "draft-a", proj_a),
    task: "Draft in A",
    composer_draft_present: true,
  }
  let draft_b = {
    ..empty_conversation(Local, "draft-b", proj_b),
    task: "Draft in B",
    composer_draft_present: true,
  }
  let model = {
    ..base.replace_device({
      ..dev.with_workspaces([proj_a, proj_b]),
      project_catalog: Some(Ok(())),
      active_project: Some(proj_b),
    }),
    is_desktop: true,
    conversations: [draft_a, draft_b],
    active_session: "draft-b",
    selected_conversation: Some(
      HostSelection({
        channel: Local,
        session: "draft-b",
        workspace: proj_b,
        record: LiveRecord,
      }),
    ),
    navigation: {
      ..AppNavigation::empty(),
      location: Some({ device: Some("local"), target: ChatDraft("draft-b"), }),
      phase: Active,
    },
  }
  // Re-entering project A reuses draft-a and updates navigation to its route.
  let (_, back_a) = update(dispatch, NewChatIn(Local, Some(proj_a)), model)
  assert_eq(back_a.active_session, "draft-a")
  assert_true(
    back_a.navigation.location is Some({ target: ChatDraft("draft-a"), .. }),
  )
  // A racing rotation for project A activates draft-a instead of adding a second draft.
  let (_, raced) = update(
    dispatch,
    SessionRotated({ channel: Local, session: "raced-a", }),
    back_a,
  )
  assert_eq(raced.active_session, "draft-a")
  assert_true(raced.find_conversation(Local, "raced-a") is None)
  // Re-entering project A while a failed stored-session load covers draft-a clears the error.
  let failed_target : ConversationSelection = {
    channel: Local,
    session: "missing-session",
    workspace: proj_a,
    record: LiveRecord,
  }
  let failed_load = {
    ..back_a,
    selected_conversation: Some(HostSelection(failed_target)),
    conversation_load_failure: Some({ target: failed_target, message: "boom", }),
  }
  let (_, recovered) = update(
    dispatch,
    NewChatIn(Local, Some(proj_a)),
    failed_load,
  )
  assert_eq(recovered.active_session, "draft-a")
  assert_true(recovered.conversation_load_failure is None)
  assert_true(
    recovered.conversation_selection().map(s => s.session) == Some("draft-a"),
  )
  // Switching project or environment via Session Tray keeps drafts independent (no Move).
  let (_, via_tray_b) = update(
    dispatch,
    SessionTray(ChooseHostProject(Local, proj_b)),
    recovered,
  )
  assert_eq(via_tray_b.active_session, "draft-b")
  assert_true(via_tray_b.composer_entry_changes.is_empty())
  let (_, via_tray_cloud) = update(
    dispatch,
    SessionTray(ChooseCloudEnvironment),
    via_tray_b,
  )
  assert_true(via_tray_cloud.composer_entry_changes.is_empty())
}

///|
test "failed, errored, worktree-bound, and previously run conversations are not reused as workspace drafts" {
  let workspace = @interop.ChannelId::Local.test_project()
  let rejected = {
    ..empty_conversation(Local, "rejected", workspace),
    run: NoRun(ended=Some(RunFailed)),
    checkout_location: Worktree(project=workspace, name="wt-rejected"),
  }
  let errored = {
    ..empty_conversation(Local, "errored", workspace),
    run: NoRun(ended=Some(RunErrored)),
  }
  let settled_after_reconnect = {
    ..empty_conversation(Local, "settled-run", workspace),
    run: NoRun(ended=None),
    last_run_id: Some("run-1"),
  }
  for conv in [rejected, errored, settled_after_reconnect] {
    assert_true(conv.has_begun())
    assert_true(conv.worth_keeping())
  }
  let model = {
    ..test_model(),
    conversations: [rejected, errored, settled_after_reconnect],
    active_session: "rejected",
  }
  assert_true(model.workspace_draft(Local, workspace) is None)
}

///|
test "archived session deep links report load errors and recover on retry" {
  let dispatch = test_dispatch()
  let deep_link : @routes.Location = {
    device: Some("local"),
    target: Session("arch-1"),
  }
  let initial = {
    ..test_model(),
    navigation: {
      ..AppNavigation::empty(),
      location: Some(deep_link),
      phase: Waiting,
    },
  }
  // Live catalog resolves empty while archived catalog fails: report the
  // failure with retry available instead of marking the deep link missing.
  let dev = initial.dev()
  let (_, after_live) = update_dev(
    dispatch,
    SessionsLoaded(
      [],
      connection_generation=dev.connection_generation,
      request_generation=dev.sessions_request_generation,
    ),
    initial,
  )
  let (_, catalog_failed) = update_dev(
    dispatch,
    ArchivedFailed(
      message="Archive store offline",
      connection_generation=dev.connection_generation,
      request_generation=dev.archived_request_generation,
    ),
    after_live,
  )
  assert_true(
    catalog_failed.navigation.phase is Failed("Archive store offline"),
  )
  assert_true(
    catalog_failed.navigation_notice()
    is Some({ message: "Archive store offline", can_retry: true, .. }),
  )
  // Retrying reloads both catalogs and opens the archived session once listed.
  let (_, retrying_catalog) = update(
    dispatch,
    Navigation(Retry),
    catalog_failed,
  )
  assert_true(retrying_catalog.navigation.phase is Waiting)
  assert_true(retrying_catalog.navigation.sessions is None)
  assert_true(retrying_catalog.navigation.archived is None)
  let retry_dev = retrying_catalog.dev()
  let (_, after_retry_live) = update_dev(
    dispatch,
    SessionsLoaded(
      [],
      connection_generation=retry_dev.connection_generation,
      request_generation=retry_dev.sessions_request_generation,
    ),
    retrying_catalog,
  )
  let (_, opened) = update_dev(
    dispatch,
    ArchivedLoaded(
      [placed_archived_item("arch-1")],
      connection_generation=retry_dev.connection_generation,
      request_generation=retry_dev.archived_request_generation,
      fresh_session="fresh",
    ),
    after_retry_live,
  )
  assert_true(opened.navigation.phase is Active)
  assert_true(
    opened.host_selection()
    is Some({ session: "arch-1", record: ArchivedRecord, .. }),
  )
  assert_true(
    opened.loading_conversation == Some({ channel: Local, session: "arch-1", }),
  )
  guard opened.active_conversation() is Some(conv) &&
    conv.is_archived_read_only() &&
    conv.sync is Reloading(generation=first_generation, ..) else {
    fail("expected archived deep link to start reloading")
  }
  // Exhausting transcript load attempts surfaces a retryable load error for the
  // archived deep link.
  let mut load_failed = opened
  for _ in 0..<TranscriptReloadMaxAttempts {
    load_failed = update_dev(
        dispatch,
        SessionLoadFailed(
          session="arch-1",
          message="Archive read failed",
          generation=first_generation,
        ),
        load_failed,
      ).1
  }
  assert_true(load_failed.loading_conversation is None)
  assert_true(
    load_failed.notifications.any(toast => {
      toast.message ==
      Raw("\{TranscriptRefreshFailedNotice} (Archive read failed)")
    }),
  )
  assert_true(
    load_failed.active_conversation() is Some(failed_conv) &&
    failed_conv.sync is ReloadFailed(..),
  )
  // Retrying the failed archived conversation clears the error, starts a fresh
  // reload generation, and recovers the archived read-only transcript.
  let (_, retrying_load) = update(
    dispatch,
    RetrySelectedConversation,
    load_failed,
  )
  assert_true(retrying_load.conversation_load_failure is None)
  assert_true(
    retrying_load.loading_conversation ==
    Some({ channel: Local, session: "arch-1", }),
  )
  guard retrying_load.active_conversation() is Some(reloading_conv) &&
    reloading_conv.sync is Reloading(generation=retry_generation, ..) &&
    retry_generation > first_generation else {
    fail("expected retry to allocate a fresh reload generation")
  }
  let (_, recovered) = update_dev(
    dispatch,
    SessionLoaded(
      session="arch-1",
      items=[],
      watermark=0,
      goal=None,
      user_submissions=[],
      goal_markers=[],
      prediction=None,
      generation=retry_generation,
    ),
    retrying_load,
  )
  assert_true(recovered.loading_conversation is None)
  assert_true(recovered.conversation_load_failure is None)
  assert_true(recovered.navigation.phase is Active)
  assert_eq(recovered.active_session, "arch-1")
  assert_true(
    recovered.active_conversation() is Some(loaded_conv) &&
    loaded_conv.is_archived_read_only() &&
    loaded_conv.sync is Synced,
  )
  assert_true(recovered.chat_column() is Transcript(..))
}
