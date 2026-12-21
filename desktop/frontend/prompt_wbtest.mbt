///|
test "host prompt snapshots resolve pending drafts once and leave captured drafts alone" {
  let host = @interop.ChannelId::Local
  let other = @interop.ChannelId::Remote("other-host")
  let home = test_model()
  let pending = {
      ..home,
      devices: [
        home.devices[0],
        Device::active({ ..empty_device_state(other), bridge: Connected, }),
      ],
    }
    .with_host_settings(_ => HostSettingsMirror::loading())
    .activate(host, "pending-prompt", host.test_project())
  assert_true(pending.active().system_prompt is None)
  assert_false(pending.active().prompt_ready())
  let settings = {
    ..host_settings(provider="deepseek", has_deepseek_key=true),
    prompt_source: "custom",
    custom_prompt: "  Host instructions\n中文\n",
  }
  let (_, loaded) = update_dev(
    test_dispatch(),
    HostSettingsLoaded(
      settings,
      connection_generation=Some(pending.focused_connection_generation()),
    ),
    pending,
  )
  let captured = loaded.active().system_prompt
  assert_true(captured is Some(text) && text.has_suffix(settings.custom_prompt))
  let changed = loaded.apply_host_settings(host, {
    ..settings,
    revision: 1,
    custom_prompt: "Changed by another client",
  })
  assert_eq(changed.active().system_prompt, captured)
  // A draft on a host whose settings have not arrived waits for that host's
  // own snapshot; another host's broadcast does not resolve it.
  let switched = changed.activate(other, "other-draft", other.test_project())
  assert_true(switched.active().system_prompt is None)
  let (_, stale) = update(
    test_dispatch(),
    FromDevice(host, HostSettingsLoaded(settings, connection_generation=None)),
    switched,
  )
  assert_true(stale.active().system_prompt is None)
  let ready = switched.apply_host_settings(other, {
    ..settings,
    custom_prompt: "Other host",
  })
  assert_true(
    ready.active().system_prompt is Some(text) && text.has_suffix("Other host"),
  )
}

///|
test "custom prompt reaches the first native /goal request and clearing restores builtin" {
  let dispatch = test_dispatch()
  let host = @interop.ChannelId::Local
  let pending = test_model()
    .with_host_settings(_ => HostSettingsMirror::loading())
    .activate(host, "goal-prompt-draft", host.test_project())
  assert_false(pending.active().prompt_ready())
  // Before host settings arrive, a fresh draft blocks submitting /goal.
  let (_, opened_before_ready) = run_slash_command(dispatch, pending, "goal")
  let (_, blocked_goal) = update(
    dispatch,
    ComposerAction(
      @composer.GoalSubmitted(
        identity=opened_before_ready.composer_input().identity,
        draft="Ship goal",
        prompt_present=false,
      ),
    ),
    opened_before_ready,
  )
  assert_true(blocked_goal.active().controls.pending is None)
  // Once custom prompt settings arrive, the draft captures them and /goal uses them.
  let custom_settings = {
    ..host_settings(provider="deepseek", has_deepseek_key=true),
    prompt_source: "custom",
    custom_prompt: "  Goal instructions\n中文\n",
  }
  let gen = pending.focused_connection_generation()
  let (_, loaded) = update_dev(
    dispatch,
    HostSettingsLoaded(custom_settings, connection_generation=Some(gen)),
    pending,
  )
  let expected_custom = custom_settings.prompt_text(
    loaded.active().engine_model,
  )
  assert_true(expected_custom.has_suffix("  Goal instructions\n中文\n"))
  assert_eq(loaded.active().system_prompt, Some(expected_custom))
  let (_, opened) = run_slash_command(dispatch, loaded, "goal")
  let (_, submitted) = update(
    dispatch,
    ComposerAction(
      @composer.GoalSubmitted(
        identity=opened.composer_input().identity,
        draft="Ship goal",
        prompt_present=false,
      ),
    ),
    opened,
  )
  assert_true(
    submitted.active().controls.pending
    is Some({ request: Setting("Ship goal"), .. }),
  )
  assert_eq(submitted.active().system_prompt, Some(expected_custom))
  // Clearing the custom text queues an empty custom_prompt patch; restoring
  // builtin_moonbit_guide restores the builtin prompt for subsequent drafts.
  let (_, edited_empty) = update(
    dispatch,
    Prompt(@prompt.Edited("")),
    submitted,
  )
  let (_, saving_empty) = update(dispatch, Prompt(@prompt.Save), edited_empty)
  assert_eq(saving_empty.dev().host_settings.pending.length(), 1)
  assert_true(
    saving_empty.dev().host_settings.pending.get(0)
    is Some({ patch: { custom_prompt: Some(""), .. }, .. }),
  )
  let cleared_settings = { ..custom_settings, revision: 1, custom_prompt: "", }
  let (_, after_clear) = update_dev(
    dispatch,
    HostSettingsApplied(cleared_settings, connection_generation=gen),
    saving_empty,
  )
  let cleared_draft = after_clear.activate(
    host,
    "cleared-custom-draft",
    host.test_project(),
  )
  guard cleared_draft.active().system_prompt is Some(cleared_prompt) else {
    fail("expected cleared custom draft to capture system prompt")
  }
  assert_false(cleared_prompt.contains("Goal instructions"))
  let (_, selecting_builtin) = update(
    dispatch,
    Prompt(@prompt.Selected("builtin_moonbit_guide")),
    after_clear,
  )
  assert_eq(selecting_builtin.dev().host_settings.pending.length(), 1)
  assert_true(
    selecting_builtin.dev().host_settings.pending.get(0)
    is Some({ patch: { prompt_source: Some("builtin_moonbit_guide"), .. }, .. }),
  )
  let builtin_settings = {
    ..cleared_settings,
    revision: 2,
    prompt_source: "builtin_moonbit_guide",
  }
  let (_, restored) = update_dev(
    dispatch,
    HostSettingsApplied(builtin_settings, connection_generation=gen),
    selecting_builtin,
  )
  let builtin_draft = restored.activate(
    host,
    "builtin-draft",
    host.test_project(),
  )
  assert_eq(
    builtin_draft.active().system_prompt,
    Some(@prompt.Model::new().text(builtin_draft.active().engine_model)),
  )
  // The original /goal conversation keeps its captured custom prompt.
  guard builtin_draft.find_conversation(host, "goal-prompt-draft")
    is Some(original_goal) else {
    fail("expected original /goal conversation to remain present")
  }
  assert_eq(original_goal.system_prompt, Some(expected_custom))
}
