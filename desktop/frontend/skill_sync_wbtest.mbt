///|
test "a snapshot cannot undo changes committed during its read" {
  let dispatch = test_dispatch()
  let library = @skills.Host(Local)
  let item = cloud_skills_test_item("alpha")
  let snapshot = test_skill_snapshot(library, [item])
  let (_, first) = test_model().read_skills(dispatch, library)
  let (_, latest) = first.read_skills(dispatch, library)
  let (_, changed) = update(
    dispatch,
    FromDevice(Local, SkillsChanged(EnabledChanged(id=item.id, enabled=false))),
    latest,
  )
  let (_, loaded) = update(
    dispatch,
    SkillsReadDone(latest.skill_read_generation, Ok(snapshot)),
    changed,
  )
  let (_, stale) = update(
    dispatch,
    SkillsReadDone(first.skill_read_generation, Ok(snapshot)),
    loaded,
  )
  assert_true(stale.skill_items(library) == [{ ..item, enabled: false, }])
  assert_true(stale.skill_reads.is_empty())
}

///|
test "a late toggle reply cannot overwrite the next client's commit" {
  let dispatch = test_dispatch()
  let library = @skills.Host(Local)
  let item = cloud_skills_test_item("alpha")
  let snapshot = test_skill_snapshot(library, [item])
  let model = { ..test_model(), skill_snapshots: [snapshot], }
  let (_, pending) = update(
    dispatch,
    Skills(@skills.ToggleEnabled(item.id)),
    model,
  )
  assert_true(pending.composer_skills(library) == [{ ..item, enabled: false, }])
  let (_, confirmed) = update(
    dispatch,
    FromDevice(Local, SkillsChanged(EnabledChanged(id=item.id, enabled=false))),
    pending,
  )
  let (_, changed) = update(
    dispatch,
    FromDevice(Local, SkillsChanged(EnabledChanged(id=item.id, enabled=true))),
    confirmed,
  )
  let (_, settled) = update(
    dispatch,
    Skills(
      @skills.ActionDone(
        request=1,
        result=Ok(EnabledChanged(id=item.id, enabled=false)),
      ),
    ),
    changed,
  )
  assert_true(settled.skill_items(library) == [item])
  assert_true(settled.composer_skills(library) == [item])
  assert_true(settled.skill_reads.is_empty())
}
