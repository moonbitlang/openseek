///|
fn wb_skill(enabled~ : Bool, name~ : String = "widget") -> Installation {
  {
    id: "acme-widget",
    skill: {
      name,
      description: "",
      registry: Some({ module_name: "acme/widget", version: "1.0.0", }),
    },
    management: Manageable,
    market: None,
    can_update: false,
    enabled,
  }
}

///|
fn wb_input(installed~ : Array[Installation]) -> Input {
  {
    library: Host(@interop.ChannelId::Local),
    installed,
    available_skills: [],
    catalog_error: None,
    refreshing: false,
    choices: [
      { value: Host(Local), key: "local", label: "Local", available: true, },
    ],
    locale: English,
  }
}

///|
fn wb_emit() -> @cmd.Emit[Msg] {
  @cmd.Emit(_ => @cmd.none)
}

///|
test "reopening skills allows immediate enable while disable has not replied" {
  let skill = wb_skill(enabled=true)
  let input = wb_input(installed=[skill])
  let toggle = ToggleEnabled(skill.id)
  let opened = State::empty().opening(input)
  let (_, pending, _) = opened.handle(wb_emit(), toggle, input)
  let reopened = pending.opening(input)
  let disabled = wb_skill(enabled=false)
  assert_true(
    reopened.effective_installed(input.library, input.installed) == [disabled],
  )
  let menu = installed_menu_input(English, reopened, input, disabled)
  assert_false(menu.locked)
  let form = reopened.native_content(input)
  assert_true(
    form.resolve("toggle:acme-widget", None)
    is Some(ToggleEnabled("acme-widget")),
  )
  assert_true(form.resolve("remove:acme-widget", None) is Some(_))
  let (_, enabling, _) = reopened.handle(wb_emit(), toggle, input)
  assert_eq(enabling.action_request, 2)
  let commit = Change::EnabledChanged(id=skill.id, enabled=false)
  let updated = wb_input(installed=[disabled])
  let (_, next, outcome) = enabling.handle(
    wb_emit(),
    ActionDone(request=1, result=Ok(commit)),
    input,
  )
  assert_true(outcome is None && next == enabling)
  let observed = next.observe(input.library, commit)
  assert_true(
    observed.effective_installed(input.library, updated.installed) == [skill],
  )
  let (_, rollback, _) = observed.handle(
    wb_emit(),
    ActionDone(request=2, result=Err("offline")),
    updated,
  )
  assert_true(
    rollback.effective_installed(input.library, updated.installed) == [disabled],
  )
}

///|
test "a matching host broadcast unlocks the skill before the toggle replies" {
  let skill = wb_skill(enabled=true)
  let input = wb_input(installed=[skill])
  let (_, pending, _) = State::empty().handle(
    wb_emit(),
    ToggleEnabled(skill.id),
    input,
  )
  let commit = Change::EnabledChanged(id=skill.id, enabled=false)
  let observed = pending.observe(input.library, commit)
  let disabled = wb_skill(enabled=false)
  let updated = wb_input(installed=[disabled])
  let menu = installed_menu_input(English, observed, updated, disabled)
  assert_false(menu.locked)
  assert_true(
    observed.native_content(updated).resolve("remove:acme-widget", None)
    is Some(_),
  )
  for result in [Ok(commit), Err("offline")] {
    let (_, next, outcome) = observed.handle(
      wb_emit(),
      ActionDone(request=1, result~),
      updated,
    )
    assert_true(outcome is None && next == observed)
  }
}

///|
test "toolbar distinguishes an empty installed library from an unread one" {
  let state = State::empty()
  let empty = wb_input(installed=[])
  let failed = state.with_library_error("offline")
  let loading = { ..state, installed_loading: true, }
  let offline = { ..empty, choices: [], }
  assert_eq(state.toolbar(empty, English).tabs[1].count, Some(0))
  assert_eq(loading.toolbar(empty, English).tabs[1].count, None)
  assert_eq(failed.toolbar(empty, English).tabs[1].count, None)
  let cached = wb_input(installed=[wb_skill(enabled=true)])
  assert_eq(failed.toolbar(cached, English).tabs[1].count, Some(1))
  let unavailable = state.toolbar(offline, English)
  assert_eq(unavailable.tabs[1].count, None)
  assert_false(unavailable.can_refresh)
}

///|
test "only the selected snapshot settles an unread or failed empty library" {
  let env = wb_input(installed=[])
  let opened = State::empty().opening(env)
  assert_true(opened.installed_loading)
  let loaded = opened.with_library_loaded(env.library, [])
  assert_false(loaded.installed_loading)
  let failed = loaded.with_library_error("offline")
  assert_true(failed.with_library_loaded(env.library, []) == loaded)
}

///|
test "revoking a library discards its preview, operations and notices" {
  let skill = wb_skill(enabled=true)
  let env = wb_input(installed=[skill])
  let opened = State::empty().opening(env)
  let (_, loading, _) = opened.handle(wb_emit(), PreviewInstalled(skill), env)
  let (_, ready, _) = loading.handle(
    wb_emit(),
    PreviewLoaded(
      library=env.library,
      request=wb_pending_request(loading.preview),
      target=Installed(skill),
      content="body",
    ),
    env,
  )
  let (_, busy, _) = ready.handle(wb_emit(), ToggleEnabled(skill.id), env)
  let failed = busy.with_library_error("offline")
  assert_true(failed.retain_libraries([env.library]) == failed)
  let revoked = failed.retain_libraries([])
  assert_true(revoked.preview is Empty && revoked.preview_library is None)
  assert_true(revoked.preview_cache.is_empty())
  assert_true(revoked.busy.is_empty() && revoked.notices.is_empty())
}

///|
/// The request number of the read a preview is waiting on.
fn wb_pending_request(preview : Preview) -> Int32 raise {
  match preview {
    Loading(request~, ..) => request
    _ => fail("expected a pending preview read")
  }
}

///|
test "enablement-only refresh preserves an open preview and its pending read" {
  let skill = wb_skill(enabled=true)
  let (_, loading, _) = State::empty().handle(
    wb_emit(),
    PreviewInstalled(skill),
    wb_input(installed=[skill]),
  )
  let request = wb_pending_request(loading.preview)
  let disabled = wb_skill(enabled=false)
  let (_, unchanged) = loading.sync_library(
    wb_emit(),
    wb_input(installed=[disabled]),
  )
  // The live mirror says disabled, but the document and the read it owns are
  // unchanged; renderers take enablement from the mirror, not from this target.
  assert_true(unchanged == loading)
  let (_, ready, _) = unchanged.handle(
    wb_emit(),
    PreviewLoaded(
      library=Host(@interop.ChannelId::Local),
      request~,
      target=Installed(skill),
      content="body",
    ),
    wb_input(installed=[disabled]),
  )
  guard ready.preview is Ready(content={ body: "body", .. }, ..) else {
    fail("the read issued before the toggle must still settle")
  }
  assert_true(ready.detail_open(Host(@interop.ChannelId::Local)))
}

///|
test "a library change to the document reloads it and drops the old read" {
  let skill = wb_skill(enabled=true)
  let (_, loading, _) = State::empty().handle(
    wb_emit(),
    PreviewInstalled(skill),
    wb_input(installed=[skill]),
  )
  let old_request = wb_pending_request(loading.preview)
  let renamed = wb_skill(enabled=true, name="renamed")
  let (_, reloading) = loading.sync_library(
    wb_emit(),
    wb_input(installed=[renamed]),
  )
  let next_request = wb_pending_request(reloading.preview)
  assert_eq(next_request, old_request + 1)
  // A reply for the pre-change snapshot is stale by target and by request.
  let (_, ignored, _) = reloading.handle(
    wb_emit(),
    PreviewLoaded(
      library=Host(@interop.ChannelId::Local),
      request=old_request,
      target=Installed(skill),
      content="stale",
    ),
    wb_input(installed=[renamed]),
  )
  assert_true(ignored == reloading)
  let (_, ready, _) = reloading.handle(
    wb_emit(),
    PreviewLoaded(
      library=Host(@interop.ChannelId::Local),
      request=next_request,
      target=Installed(renamed),
      content="fresh",
    ),
    wb_input(installed=[renamed]),
  )
  guard ready.preview is Ready(content={ body: "fresh", .. }, ..) else {
    fail("the replacement read must settle")
  }
}

///|
test "the native form uses the update supplied by the inventory" {
  let published : Skill[RegistryRef] = {
    name: "widget",
    description: "",
    registry: { module_name: "acme/widget", version: "2.0.0", },
  }
  let installation = {
    ..wb_skill(enabled=true),
    market: Some(published),
    can_update: true,
  }
  let state = State::empty()
  let input = wb_input(installed=[installation])
  let entries = state.visible_entries(input)
  let filtered = { ..state, section: InstalledSkills, filter: WithUpdates, }
  assert_true(filtered.visible_entries(input) == entries)
  for page in [state, filtered] {
    let form = page.native_content(input)
    assert_true(
      form.items.any(row => {
        row
        is {
          "kind": "skillCard",
          "preview": { "id": "preview:acme-widget", .. },
          "primary": { "id": "update:acme-widget", .. },
          "menu": Array(actions),
          ..
        } &&
        actions.any(action => action is { "id": "toggle:acme-widget", .. }) &&
        actions.any(action => action is { "id": "remove:acme-widget", .. })
      }),
    )
    assert_true(
      form.resolve("toggle:acme-widget", None)
      is Some(ToggleEnabled("acme-widget")),
    )
    assert_true(
      form.resolve("preview:acme-widget", None) is Some(PreviewInstalled(_)),
    )
    assert_true(
      form.resolve("update:acme-widget", None) is Some(Update(item)) &&
      item == published,
    )
    assert_true(form.resolve("install:acme/widget@2.0.0", None) is None)
  }
  let blocked = wb_input(installed=[{ ..installation, can_update: false, }])
  assert_true(filtered.visible_entries(blocked).is_empty())
  assert_true(
    state.native_content(blocked).resolve("update:acme-widget", None) is None,
  )
}

///|
test "local skills remain manageable without catalog entries or a registry identity" {
  let item = wb_skill(enabled=false)
  let handwritten = {
    ..item,
    management: ToggleOnly,
    skill: { ..item.skill, registry: None, },
  }
  let input = {
    ..wb_input(installed=[handwritten]),
    catalog_error: Some("offline"),
  }
  let state = State::empty()
  assert_true(
    state.list_messages(input, state.visible_entries(input)) ==
    [("offline", true)],
  )
  let form = state.native_content(input)
  assert_true(
    form.resolve("toggle:acme-widget", None) is Some(ToggleEnabled(_)),
  )
  assert_true(form.resolve("remove:acme-widget", None) is None)
  let disabled = { ..state, section: InstalledSkills, filter: DisabledSkills, }
  assert_eq(disabled.visible_entries(input).length(), 1)
  let enabled = { ..disabled, filter: EnabledSkills, }
  assert_true(enabled.visible_entries(input).is_empty())
}

///|
test "catalog failure leaves manageable installations actionable" {
  let input = {
    ..wb_input(installed=[wb_skill(enabled=true)]),
    catalog_error: Some("offline"),
  }
  let form = State::empty().native_content(input)
  assert_true(
    form.resolve("toggle:acme-widget", None) is Some(ToggleEnabled(_)),
  )
  assert_true(form.resolve("remove:acme-widget", None) is Some(_))
  assert_true(form.resolve("install:acme/widget@1.0.0", None) is None)
}

///|
test "an unread library never offers installation based on market data alone" {
  let item = market_skill({
    name: "acme/widget",
    module_name: "acme/widget",
    version: "1.0.0",
    description: "Build widgets fast.",
    author: "acme",
    repository: "https://example.com/acme/widget",
  })
  let input = { ..wb_input(installed=[]), available_skills: [item], }
  let state = State::empty()
  let id = "install:acme/widget@1.0.0"
  assert_true(state.native_content(input).resolve(id, None) is Some(Install(_)))
  let failed = state.with_library_error("offline")
  assert_true(failed.native_content(input).resolve(id, None) is None)
}
