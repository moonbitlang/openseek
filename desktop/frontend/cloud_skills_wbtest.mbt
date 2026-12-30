///|
fn cloud_skills_test_account(token : String) -> @protocol.AccountSession {
  { token, user: { user_id: token, login: token, avatar_url: "", }, }
}

///|
fn cloud_skills_test_item(
  id : String,
  management~ : @protocol.SkillManagement = Manageable,
) -> @skills.Installation {
  {
    id,
    skill: {
      name: id,
      description: "",
      registry: Some({ module_name: "acme/\{id}", version: "1.0.0", }),
    },
    enabled: true,
    management,
    market: None,
    can_update: false,
  }
}

///|
fn test_skill_snapshot(
  library : @skills.Library,
  items : Array[@skills.Installation],
) -> SkillSnapshot {
  {
    library,
    items,
    available_skills: [],
    builtin_errors: [],
    catalog_error: None,
  }
}

///|
/// A browser page with no device, as browser Cloud is.
fn hostless_test_model() -> Model {
  let model = test_model()
  {
    ..model,
    is_desktop: false,
    devices: [],
    console: { ..model.console, page_device: None, },
  }
}

///|
test "the Skills page shows Cloud's library without a host and on request" {
  let account = cloud_skills_test_account("ts_A")
  let desktop = { ..test_model(), account: Some(account), }
  // A signed-in Desktop offers both libraries and starts on the device.
  let input = desktop.skills_input()
  assert_true(input.library == Host(desktop.focused))
  assert_eq(input.choices.length(), 2)
  guard desktop.cloud_skills_access() is Some(access) else { fail("signed in") }
  let (_, chosen) = update(
    test_dispatch(),
    Skills(@skills.SelectLibrary(Cloud(access))),
    desktop,
  )
  assert_true(chosen.skills_input().library == Cloud(access))
  // Signed out, a chosen Cloud library is not available.
  let signed_out = { ..chosen, account: None, }
  assert_true(signed_out.skills_input().library == Host(signed_out.focused))
  assert_eq(signed_out.skills_input().choices.length(), 1)
  // A browser page without a host has only the Cloud library.
  let browser = { ..hostless_test_model(), account: Some(account), }
  assert_true(browser.skills_input().library is Cloud(_))
  assert_eq(browser.skills_input().choices.length(), 1)
}

///|
test "the selector selects the Cloud library and reads it" {
  let dispatch = test_dispatch()
  let model = {
    ..test_model(),
    account: Some(cloud_skills_test_account("ts_A")),
    skills_dialog_open: true,
  }
  guard model.cloud_skills_access() is Some(access) else { fail("signed in") }
  let (_, switched) = update(
    dispatch,
    Skills(@skills.SelectLibrary(Cloud(access))),
    model,
  )
  assert_true(switched.skills.selection() == Some(Cloud(access)))
  assert_true(switched.skill_read_generation > model.skill_read_generation)
  assert_true(switched.skills_input().library is Cloud(_))
  // Selecting the shown library again changes nothing.
  let (_, again) = update(
    dispatch,
    Skills(@skills.SelectLibrary(Cloud(access))),
    switched,
  )
  assert_true(again.skills.selection() == Some(Cloud(access)))
  assert_eq(again.skill_read_generation, switched.skill_read_generation)
  assert_true(again.skills == switched.skills)
}

///|
test "a failed Cloud refresh keeps the last successful snapshot and reports the error" {
  let dispatch = test_dispatch()
  let model = {
    ..hostless_test_model(),
    account: Some(cloud_skills_test_account("ts_A")),
  }
  guard model.cloud_skills_access() is Some(access) else { fail("signed in") }
  let items = [
    cloud_skills_test_item("typst", management=Fixed),
    cloud_skills_test_item("alpha"),
  ]
  let library = @skills.Cloud(access)
  let (_, loading) = model.read_skills(dispatch, library)
  let (_, loaded) = update(
    dispatch,
    SkillsReadDone(
      loading.skill_read_generation,
      Ok(test_skill_snapshot(library, items)),
    ),
    loading,
  )
  assert_true(loaded.skill_items(library) == items)
  assert_true(loaded.skills_input().installed == items)
  let (_, refreshing) = loaded.read_skills(dispatch, library)
  let (_, failed) = update(
    dispatch,
    SkillsReadDone(
      refreshing.skill_read_generation,
      Err("Cloud is unreachable."),
    ),
    refreshing,
  )
  assert_true(failed.skill_items(library) == items)
  assert_true(failed.skills_input().installed == items)
  assert_true(
    failed.skills == loaded.skills.with_library_error("Cloud is unreachable."),
  )
}

///|
test "a Cloud reply cannot overwrite a snapshot read with a newer token" {
  let dispatch = test_dispatch()
  let account = cloud_skills_test_account("ts_A")
  let model = { ..hostless_test_model(), account: Some(account), }
  guard model.cloud_skills_access() is Some(access) else { fail("signed in") }
  let (_, loading) = model.read_skills(dispatch, Cloud(access))
  let next = { ..access, token: "ts_new", }
  let items = [cloud_skills_test_item("alpha")]
  let renewed = {
    ..loading,
    account: Some({ ..account, token: next.token, }),
    skill_snapshots: [test_skill_snapshot(Cloud(next), items)],
  }
  let (_, stale) = update(
    dispatch,
    SkillsReadDone(
      loading.skill_read_generation,
      Ok(test_skill_snapshot(Cloud(access), [])),
    ),
    renewed,
  )
  assert_eq(stale.skill_snapshots.length(), 1)
  assert_true(stale.skills_input().installed == items)
}

///|
test "an account change drops the previous account's Cloud skills" {
  let dispatch = test_dispatch()
  let model = {
    ..test_model(),
    account: Some(cloud_skills_test_account("ts_A")),
  }
  guard model.cloud_skills_access() is Some(access) else { fail("signed in") }
  let snapshot = test_skill_snapshot(Cloud(access), [
    cloud_skills_test_item("alpha"),
  ])
  let model = { ..model, skill_snapshots: [snapshot], }
  let (_, loading) = model.read_skills(dispatch, snapshot.library)
  let (_, changed) = update(
    dispatch,
    AccountLoaded(
      model.account_epoch,
      Ok(Some(cloud_skills_test_account("ts_B"))),
    ),
    loading,
  )
  assert_true(changed.skill_items(snapshot.library).is_empty())
  guard changed.cloud_skills_access() is Some(next) else { fail("signed in") }
  let (_, stale) = update(
    dispatch,
    SkillsReadDone(loading.skill_read_generation, Ok(snapshot)),
    changed,
  )
  assert_true(stale.skill_items(snapshot.library).is_empty())
  assert_true(stale.skill_items(Cloud(next)).is_empty())
  let (_, same) = update(
    dispatch,
    AccountLoaded(model.account_epoch, Ok(model.account)),
    model,
  )
  assert_true(same.skill_items(snapshot.library) == snapshot.items)
}

///|
test "Cloud Skills and Composer share a snapshot without committing a pending toggle" {
  let dispatch = test_dispatch()
  let model = integrated_cloud_model()
  guard model.cloud_skills_access() is Some(access) else { fail("signed in") }
  let library = @skills.Cloud(access)
  let item = cloud_skills_test_item("alpha")
  let (_, loading) = model.read_skills(dispatch, library)
  let (_, loaded) = update(
    dispatch,
    SkillsReadDone(
      loading.skill_read_generation,
      Ok(test_skill_snapshot(library, [item])),
    ),
    loading,
  )
  assert_true(loaded.skills_input().installed == [item])
  assert_true(loaded.composer_input().installed_skills == [item])
  let (_, pending) = update(
    dispatch,
    Skills(@skills.ToggleEnabled(item.id)),
    loaded,
  )
  assert_true(pending.skill_items(library) == [item])
  assert_true(
    pending.composer_input().installed_skills == [{ ..item, enabled: false, }],
  )
}
