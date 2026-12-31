///|
test "scheduled session blocks direct send until the host reports completion" {
  let base = test_model()
  let conv = { ..base.active(), task: "Are you there?", }
  let run : @protocol.ScheduleRun = {
    id: "run",
    schedule_id: "plan",
    name: "task",
    workspace: "/workspace",
    session: conv.session_id,
    started_at: 1,
    finished_at: None,
    status: Running,
    log_path: Some("/run.log"),
  }
  let model = {
    ..base.replace_conversation(conv),
    screen: Chat,
    schedules: {
      ..SchedulePage::empty(),
      owner: Some(Device(base.focused)),
      snapshot: { entries: [], runs: [run], },
    },
  }
  assert_true(model.scheduled_session_read_only(conv))
  assert_true(model.wants_schedule_updates())
  let (_, sent) = update(test_dispatch(), Send, model)
  assert_true(sent.active().run == conv.run)
  assert_eq(sent.active().task, conv.task)
  let (_, steered) = update(
    test_dispatch(),
    ComposerAction(
      @composer.FollowupSubmitted(
        identity=model.composer_input().identity,
        draft={ task: conv.task, mentions: [], images: [], },
        attachments=[],
        choice=@composer.SteerNow,
      ),
    ),
    model,
  )
  assert_true(steered.active().run == conv.run)
  let completed = {
    ..model,
    schedules: {
      ..model.schedules,
      snapshot: {
        entries: [],
        runs: [{ ..run, status: Succeeded, finished_at: Some(2), }],
      },
    },
  }
  assert_false(completed.scheduled_session_read_only(conv))
  assert_false(completed.wants_schedule_updates())
  let unknown = { ..conv, session_id: "scheduled-unknown", }
  assert_true(base.scheduled_session_read_only(unknown))
  assert_false(base.scheduled_session_read_only(conv))
  // Checking the chat in the background must not retarget a saved draft.
  let other = @interop.ChannelId::Remote("builder")
  let draft = Some({ ..ScheduleForm::empty(), task: "Inspect", })
  let watching = {
    ..model.replace_conversation(unknown),
    active_session: unknown.session_id,
    devices: [..model.devices, Device::active(empty_device_state(other))],
    schedules: {
      ..SchedulePage::empty(),
      owner: Some(Device(other)),
      form: draft,
    },
  }
  let (_, polling) = update_schedules(test_dispatch(), Poll, watching)
  assert_true(polling.active().schedule_check is Checking)
  let (_, finished) = update(
    test_dispatch(),
    FromDevice(
      base.focused,
      ScheduledSessionChecked(unknown.session_id, Finished),
    ),
    polling,
  )
  assert_false(finished.scheduled_session_read_only(finished.active()))
  assert_true(finished.schedules == watching.schedules)
}

///|
test "scheduled status refresh cannot remain busy on a previous host" {
  let base = test_model()
  let model = {
    ..base,
    schedules_dialog_open: true,
    schedules: {
      ..SchedulePage::empty(),
      owner: Some(Device(@interop.ChannelId::Remote("other"))),
      pending: Some(Change),
      sequence: 4,
    },
  }
  let (_, refreshed) = update_schedules(test_dispatch(), Poll, model)
  assert_true(refreshed.schedules.owner == Some(Device(base.focused)))
  assert_true(refreshed.schedules.sequence > 4)
  assert_true(refreshed.schedules.pending is Some(Refresh))
}

///|
test "reopening schedules and switching hosts preserve a pending save acknowledgement" {
  let base = test_model()
  let page = {
    ..SchedulePage::empty(),
    owner: Some(Device(base.focused)),
    pending: Some(Change),
    sequence: 7,
    form: Some(ScheduleForm::empty()),
  }
  let (_, opened) = open_schedules(test_dispatch(), { ..base, schedules: page, })
  assert_eq(opened.schedules.sequence, 7)
  assert_true(opened.schedules.pending is Some(Change))
  let (_, saved) = update_schedules(
    test_dispatch(),
    Loaded(Device(base.focused), 7, true, Snapshot({ entries: [], runs: [], })),
    { ..opened, focused: @interop.ChannelId::Remote("other"), },
  )
  assert_true(saved.schedules.pending is None)
  assert_true(saved.schedules.form is None)
}

///|
test "a schedule action during a background refresh is sent, not dropped" {
  let base = test_model()
  let model = {
    ..base,
    schedules_dialog_open: true,
    schedules: { ..SchedulePage::empty(), owner: Some(Device(base.focused)), },
  }
  let (_, refreshing) = update_schedules(test_dispatch(), Poll, model)
  assert_true(refreshing.schedules.pending is Some(Refresh))
  assert_false(refreshing.schedules.changing())
  let refresh = refreshing.schedules.sequence
  let (_, pausing) = update_schedules(
    test_dispatch(),
    Action("plan", Pause),
    refreshing,
  )
  assert_true(pausing.schedules.pending is Some(Change))
  assert_true(pausing.schedules.sequence > refresh)
  // While the change is in flight, a poll and a second change wait for it.
  let (_, polled) = update_schedules(test_dispatch(), Poll, pausing)
  assert_eq(polled.schedules.sequence, pausing.schedules.sequence)
  let (_, again) = update_schedules(
    test_dispatch(),
    Action("plan", Resume),
    polled,
  )
  assert_eq(again.schedules.sequence, pausing.schedules.sequence)
  // The superseded refresh reply cannot overwrite the change's snapshot.
  let entry : @protocol.ScheduleEntry = {
    id: "plan",
    spec: {
      name: "task",
      workspace: None,
      task: "work",
      model: None,
      timing: Every(30),
      timeout_minutes: 30,
    },
    state: Active(next_at=1),
    run_requested: false,
    skipped: None,
  }
  let (_, stale) = update_schedules(
    test_dispatch(),
    Loaded(
      Device(base.focused),
      refresh,
      false,
      Snapshot({ entries: [entry], runs: [], }),
    ),
    again,
  )
  assert_true(stale.schedules.pending is Some(Change))
  let paused = { ..entry, state: Paused(Manual), }
  let (_, settled) = update_schedules(
    test_dispatch(),
    Loaded(
      Device(base.focused),
      pausing.schedules.sequence,
      false,
      Snapshot({ entries: [paused], runs: [], }),
    ),
    stale,
  )
  assert_true(settled.schedules.pending is None)
  assert_eq(settled.schedules.snapshot.entries, [paused])
}

///|
test "a declined schedule change keeps the draft and explains why" {
  let base = test_model()
  let form = { ..ScheduleForm::empty(), name: "Nightly", task: "check", }
  let model = {
    ..base,
    schedules_dialog_open: true,
    schedules: {
      ..SchedulePage::empty(),
      owner: Some(Device(base.focused)),
      form: Some(form),
      pending: Some(Change),
      sequence: 3,
    },
  }
  let (_, declined) = update_schedules(
    test_dispatch(),
    Loaded(Device(base.focused), 3, true, Declined(UnattachedProject)),
    model,
  )
  assert_true(declined.schedules.pending is None)
  assert_true(declined.schedules.form == Some(form))
  assert_eq(
    declined.schedules.error,
    Some(schedule_refusal_text(English, UnattachedProject)),
  )
  let (_, renamed) = update_schedules(
    test_dispatch(),
    Field(Name("Weekly")),
    declined,
  )
  assert_eq(renamed.schedules.form.map(form => form.name), Some("Weekly"))
  let (_, automatic) = update_schedules(
    test_dispatch(),
    Field(Workspace(None)),
    {
      ..renamed,
      schedules: {
        ..renamed.schedules,
        form: Some({ ..form, workspace: Some("/p"), }),
      },
    },
  )
  assert_eq(automatic.schedules.form.map(form => form.workspace), Some(None))
}

///|
test "schedule location follows the picker across refreshes without changing the conversation" {
  let dispatch = test_dispatch()
  let base = integrated_cloud_model()
  let remote = @interop.ChannelId::Remote("builder")
  let host = Device::active({
    ..empty_device_state(remote),
    bridge: Connected,
    workspaces: [remote.test_workspace()],
  })
  let (_, opened) = update(dispatch, OpenSchedules, {
    ..base,
    devices: [..base.devices, host],
  })
  let picker = opened.schedules.native_form(
    opened.locale,
    [],
    opened.schedule_selector(),
  )
  let choose = picker.resolve("source:device:remote.builder", None).unwrap()
  let (_, selected) = update(dispatch, choose, opened)
  let target = ScheduleOwner::Device(remote)
  let reply = SchedulePageMsg::Loaded(
    target,
    selected.schedules.sequence,
    false,
    Snapshot(selected.schedules.snapshot),
  )
  let (_, loaded) = update_schedules(dispatch, reply, selected)
  let (_, device) = update_schedules(dispatch, Poll, loaded)
  assert_true(device.schedules.sequence > selected.schedules.sequence)
  assert_true(device.schedules.owner == Some(target))
  assert_true(device.focused == base.focused)
  assert_true(device.cloud_identity() == base.cloud_identity())
  assert_true(
    device.schedule_device().unwrap().workspace_uris() ==
    [remote.test_project()],
  )
  let owner = opened.schedules.owner.unwrap()
  let form = {
    ..ScheduleForm::empty(),
    task: "Inspect",
    workspace: Some("/repo"),
  }
  let (_, cloud) = update_schedules(dispatch, SelectSource(owner), {
    ..device,
    schedules: { ..device.schedules, form: Some(form), },
  })
  assert_true(
    cloud.schedules.form is Some({ task: "Inspect", workspace: None, .. }),
  )
  assert_true(cloud.schedule_device() is None)
  let stale = SchedulePageMsg::Loaded(
    owner,
    opened.schedules.sequence,
    false,
    BridgeFailed("stale"),
  )
  let (_, late) = update_schedules(dispatch, stale, cloud)
  assert_true(late.schedules == cloud.schedules)
}

///|
test "schedules reject switching an existing plan or choosing an unavailable device" {
  let dispatch = test_dispatch()
  let (_, model) = open_schedules(dispatch, integrated_cloud_model())
  let select_local = SchedulePageMsg::SelectSource(Device(Local))
  let offline = model.with_dev(dev => { ..dev, bridge: Connecting, })
  let (_, blocked) = update_schedules(dispatch, select_local, offline)
  assert_true(blocked.schedules == offline.schedules)
  let editing = {
    ..model,
    schedules: {
      ..model.schedules,
      form: Some({ ..ScheduleForm::empty(), id: Some("plan"), }),
    },
  }
  let (_, blocked) = update_schedules(dispatch, select_local, editing)
  assert_true(blocked.schedules == editing.schedules)
  let (_, signed_out) = open_schedules(dispatch, test_model())
  assert_false(
    signed_out.schedule_selector().choices.any(choice => {
      choice.value is Cloud(_, _)
    }),
  )
}

///|
test "cloud schedules never reuse device paths or an earlier account's reply" {
  let model = integrated_cloud_model()
  let (_, opened) = open_schedules(test_dispatch(), model)
  let page = opened.schedules
  assert_true(
    page.owner == Some(Cloud(Some("fixture-user"), model.account_epoch)),
  )
  let draft = {
    ..ScheduleForm::empty(),
    name: "Daily",
    task: "Check",
    workspace: Some("/local"),
  }
  assert_true(
    schedule_form_spec(model.schedule_owner(), draft)
    is Ok({ workspace: None, .. }),
  )
  assert_true(
    schedule_form_spec(Device(model.focused), draft)
    is Ok({ workspace: Some("/local"), .. }),
  )
  let rotated = { ..opened, account_epoch: opened.account_epoch + 1, }
  let (_, stale) = update_schedules(
    test_dispatch(),
    Loaded(
      page.owner.unwrap(),
      page.sequence,
      false,
      BridgeFailed("old request"),
    ),
    rotated,
  )
  assert_true(stale.schedules.error is None)
  let (_, reopened) = open_schedules(test_dispatch(), stale)
  assert_true(reopened.schedules.owner != page.owner)
  assert_true(reopened.schedules.sequence > page.sequence)
}

///|
test "opening a retired cloud run keeps the task visible with an error" {
  let (_, model) = open_schedules(test_dispatch(), integrated_cloud_model())
  let run : @protocol.ScheduleRun = {
    id: "run",
    schedule_id: "plan",
    name: "task",
    workspace: "deleted",
    session: "deleted",
    started_at: 1,
    finished_at: Some(2),
    status: Succeeded,
    log_path: None,
  }
  let (_, next) = update_schedules(test_dispatch(), Open(run), {
    ..model,
    cloud: { ..model.cloud, retired: [run.session], },
  })
  assert_true(next.schedules_dialog_open)
  assert_eq(next.schedules.error, Some(ui(model.locale, SessionUnavailable)))
  assert_true(next.cloud_identity() == model.cloud_identity())
}

///|
test "a cloud reservation blocks interaction before generation starts" {
  let model = integrated_cloud_model()
  let cloud = {
    ..model.cloud,
    sessions: [{ ..model.cloud.sessions[0], scheduled: true, }],
  }
  let reserved = { ..model, cloud, }
  assert_true(reserved.scheduled_cloud_run())
  assert_true(reserved.cloud_composer_input() is None)
  assert_true(reserved.quote_screen() is None)
  assert_true(reserved.native_editor_presentation() is Hidden)
  assert_false(cloud.can_compose("cloud-a"))
  assert_false(cloud.can_delete("cloud-a"))
  assert_false(cloud.can_choose_settings("cloud-a"))
  let (_, polling) = update_schedules(test_dispatch(), Poll, reserved)
  assert_true(polling.cloud.list_status is Refreshing)
  assert_true(polling.schedules.pending is None)
  assert_true({ ..model, account: None, }.schedule_owner() is Cloud(None, _))
}

///|
test "automatic workspace directory and save-and-run-now defaults work without selecting a project" {
  let dispatch = test_dispatch()
  let base = test_model().with_dev(dev => {
    ..dev.with_workspaces([]),
    active_store: None,
  })
  let model = {
    ..base,
    schedules_dialog_open: true,
    schedules: { ..SchedulePage::empty(), owner: Some(Device(base.focused)), },
  }
  let (_, opened) = update_schedules(dispatch, New, model)
  guard opened.schedules.form is Some(initial_form) else {
    fail("expected New to open the schedule form")
  }
  assert_eq(initial_form.workspace, None)
  assert_false(initial_form.once)
  assert_eq(initial_form.minutes, "30")
  assert_eq(initial_form.timeout, "30")
  let (_, named) = update_schedules(
    dispatch,
    Field(Name("  Nightly  ")),
    opened,
  )
  let (_, tasked) = update_schedules(
    dispatch,
    Field(Task("Check repository")),
    named,
  )
  guard tasked.schedules.form is Some(ready_form) else {
    fail("expected schedule form to remain open")
  }
  guard schedule_form_spec(Device(base.focused), ready_form) is Ok(spec) else {
    fail("expected default automatic workspace schedule spec to be valid")
  }
  assert_eq(spec.name, "Nightly")
  assert_eq(spec.workspace, None)
  assert_eq(spec.task, "Check repository")
  assert_eq(spec.model, None)
  assert_eq(spec.timing, Every(30))
  assert_eq(spec.timeout_minutes, 30)
  // Save and run now works with workspace=None and no projects attached.
  let (_, saving) = update_schedules(dispatch, Save(true), tasked)
  assert_true(saving.schedules.pending is Some(Change))
  assert_true(saving.schedules.error is None)
  assert_true(saving.schedules.owner == Some(Device(base.focused)))
  let entry : @protocol.ScheduleEntry = {
    id: "auto-plan",
    spec,
    state: Active(next_at=100),
    run_requested: true,
    skipped: None,
  }
  let (_, saved) = update_schedules(
    dispatch,
    Loaded(
      Device(base.focused),
      saving.schedules.sequence,
      true,
      Snapshot({ entries: [entry], runs: [], }),
    ),
    saving,
  )
  assert_true(saved.schedules.pending is None)
  assert_true(saved.schedules.form is None)
  assert_eq(saved.schedules.snapshot.entries, [entry])
  // Editing the saved automatic-workspace schedule keeps workspace=None.
  let (_, editing) = update_schedules(dispatch, Edit("auto-plan"), saved)
  assert_eq(editing.schedules.form.map(form => form.workspace), Some(None))
}

///|
test "schedules modal opens and closes via ui/modal without root native_dialog_ops" {
  let dispatch = test_dispatch()
  let base = test_model()
  assert_false(base.schedules_dialog_open)
  assert_false(base.web_schedules_dialog_open())
  assert_false(covering_overlay(base))
  assert_false(base.wants_schedule_updates())

  let (_, opened) = update(dispatch, OpenSchedules, base)
  assert_true(opened.schedules_dialog_open)
  assert_true(opened.web_schedules_dialog_open())
  assert_true(covering_overlay(opened))
  assert_true(opened.wants_schedule_updates())
  // ui/modal owns native <dialog> showModal/close; root reconciliation must not
  // emit duplicate native_dialog_ops for the schedules modal.
  assert_true(native_dialog_ops(base, opened).is_empty())

  // Host incompatibility gate stays active inside the web schedules modal.
  let incompatible = opened.with_dev(dev => { ..dev, bridge: HostIncompatible, })
  assert_true(incompatible.schedules_host_incompatible())
  assert_true(incompatible.web_schedules_dialog_open())
  assert_true(native_dialog_ops(opened, incompatible).is_empty())

  let (_, closed) = update(dispatch, CloseSchedules, opened)
  assert_false(closed.schedules_dialog_open)
  assert_false(closed.web_schedules_dialog_open())
  assert_false(covering_overlay(closed))
  assert_false(closed.wants_schedule_updates())
  assert_true(native_dialog_ops(opened, closed).is_empty())

  // Switching between schedules and settings only emits root dialog ops for
  // settings-dialog, never for schedules-dialog.
  let (_, settings_open) = update(dispatch, OpenSetup, opened)
  assert_false(settings_open.schedules_dialog_open)
  assert_true(settings_open.settings_open)
  assert_true(
    native_dialog_ops(opened, settings_open) is [Show("settings-dialog")],
  )
  let (_, reopened) = update(dispatch, OpenSchedules, settings_open)
  assert_true(reopened.schedules_dialog_open)
  assert_false(reopened.settings_open)
  assert_true(
    native_dialog_ops(settings_open, reopened) is [Close("settings-dialog")],
  )
}
