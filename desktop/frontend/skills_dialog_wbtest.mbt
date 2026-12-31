///|
test "skills and nested detail modals own native dialog lifecycle without root native_dialog_ops" {
  let dispatch = test_dispatch()
  let library = @skills.Host(Local)
  let item = cloud_skills_test_item("alpha")
  let base = {
    ..test_model(),
    skill_snapshots: [test_skill_snapshot(library, [item])],
  }
  assert_false(base.skills_dialog_open)
  assert_false(base.skills_detail_dialog_open())
  assert_false(covering_overlay(base))
  assert_false(should_sync_skills_diagrams(base, base))

  // Opening Skills sets skills_dialog_open without emitting root native_dialog_ops.
  let (_, list_open) = update(dispatch, OpenSkills, base)
  assert_true(list_open.skills_dialog_open)
  assert_false(list_open.skills_detail_dialog_open())
  assert_true(covering_overlay(list_open))
  assert_true(native_dialog_ops(base, list_open).is_empty())
  assert_false(should_sync_skills_diagrams(base, list_open))

  // Opening a skill preview opens the nested detail dialog above Skills without
  // emitting root native_dialog_ops, and schedules diagram synchronization.
  let (_, detail_open) = update(
    dispatch,
    Skills(@skills.PreviewInstalled(item)),
    list_open,
  )
  assert_true(detail_open.skills_dialog_open)
  assert_true(detail_open.skills_detail_dialog_open())
  assert_true(covering_overlay(detail_open))
  assert_true(native_dialog_ops(list_open, detail_open).is_empty())
  assert_true(should_sync_skills_diagrams(list_open, detail_open))

  // Theme changes while detail is open keep diagram synchronization active.
  let (_, dark_detail) = update(dispatch, ThemeChanged("dark"), detail_open)
  assert_true(dark_detail.skills_detail_dialog_open())
  assert_true(should_sync_skills_diagrams(detail_open, dark_detail))

  // Closing the nested detail dialog returns to the list dialog, triggers
  // diagram disposal, and emits no root native_dialog_ops.
  let (_, back_to_list) = update(
    dispatch,
    Skills(@skills.BackToList),
    dark_detail,
  )
  assert_true(back_to_list.skills_dialog_open)
  assert_false(back_to_list.skills_detail_dialog_open())
  assert_true(covering_overlay(back_to_list))
  assert_true(native_dialog_ops(dark_detail, back_to_list).is_empty())
  assert_true(should_sync_skills_diagrams(dark_detail, back_to_list))
  assert_false(should_sync_skills_diagrams(back_to_list, back_to_list))

  // Repeated BackToList is idempotent and never reopens detail.
  let (_, back_again) = update(
    dispatch,
    Skills(@skills.BackToList),
    back_to_list,
  )
  assert_true(back_again.skills_dialog_open)
  assert_false(back_again.skills_detail_dialog_open())

  // Closing Skills dismisses the outer modal cleanly.
  let (_, closed) = update(dispatch, CloseSkills, back_again)
  assert_false(closed.skills_dialog_open)
  assert_false(closed.skills_detail_dialog_open())
  assert_false(covering_overlay(closed))
  assert_true(native_dialog_ops(back_again, closed).is_empty())

  // Repeated CloseSkills is idempotent and never reopens Skills.
  let (_, closed_again) = update(dispatch, CloseSkills, closed)
  assert_false(closed_again.skills_dialog_open)
}

///|
test "switching from settings to skills only closes legacy settings in native_dialog_ops" {
  let dispatch = test_dispatch()
  let (_, settings) = update(dispatch, OpenSetup, test_model())
  assert_true(settings.settings_open)
  let (_, skills) = update(dispatch, OpenSkills, settings)
  assert_false(skills.settings_open)
  assert_true(skills.skills_dialog_open)
  assert_true(native_dialog_ops(settings, skills) is [Close("settings-dialog")])
}

///|
test "navigating away while skill detail is open dismisses both modals without native_dialog_ops" {
  let dispatch = test_dispatch()
  let library = @skills.Host(Local)
  let item = cloud_skills_test_item("alpha")
  let base = {
    ..test_model(),
    skill_snapshots: [test_skill_snapshot(library, [item])],
  }
  let (_, list_open) = update(dispatch, OpenSkills, base)
  let (_, detail_open) = update(
    dispatch,
    Skills(@skills.PreviewInstalled(item)),
    list_open,
  )
  assert_true(detail_open.skills_dialog_open)
  assert_true(detail_open.skills_detail_dialog_open())

  let (_, navigated) = update(dispatch, NewChat, detail_open)
  assert_false(navigated.skills_dialog_open)
  assert_false(navigated.skills_detail_dialog_open())
  assert_true(native_dialog_ops(detail_open, navigated).is_empty())
  assert_true(should_sync_skills_diagrams(detail_open, navigated))
}
