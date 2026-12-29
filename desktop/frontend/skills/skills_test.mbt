// The page's contract as the shell sees it: what it draws, what it asks the
// root for, and what a reply from a device that is no longer focused may do.
// Nothing here reads inside `State` — a run is built by driving the same
// entry points `frontend` drives.

///|
fn emit() -> @cmd.Emit[@skills.Msg] {
  @cmd.Emit(_ => @cmd.none)
}

///|
fn other_device() -> @skills.Library {
  @skills.Host(@interop.ChannelId::Remote("d_b"))
}

///|
fn input(
  installed~ : Array[@skills.Installation] = [],
  library~ : @skills.Library = @skills.Host(@interop.ChannelId::Local),
) -> @skills.Input {
  let key = match library {
    Host(channel) => channel.uri_authority()
    Cloud(_) => "cloud"
  }
  {
    library,
    installed,
    available_skills: if installed.is_empty() {
      [market_item()]
    } else {
      []
    },
    catalog_error: None,
    refreshing: false,
    choices: [{ value: library, key, label: key, available: true, }],
    locale: English,
  }
}

///|
fn market_item(
  version~ : String = "1.0.0",
  module_name~ : String = "acme/widget",
) -> @skills.Skill[@skills.RegistryRef] {
  {
    name: module_name,
    registry: { module_name, version, },
    description: "Build widgets fast.",
  }
}

///|
fn installed_widget(
  version~ : String = "1.0.0",
  can_update~ : Bool = false,
) -> @skills.Installation {
  {
    id: "acme-widget",
    skill: {
      name: "widget",
      description: "",
      registry: Some({ module_name: "acme/widget", version, }),
    },
    management: Manageable,
    market: Some(market_item()),
    can_update,
    enabled: true,
  }
}

///|
test "a duplicate refresh while loading is a no-op" {
  let ready = @skills.State::empty()
  let (_, refreshed, outcome) = ready.handle(
    emit(),
    @skills.RefreshCatalog,
    input(),
  )
  assert_true(
    outcome is Some(LibraryRefresh(library)) && library == input().library,
  )
  let (_, duplicate, repeated) = refreshed.handle(
    emit(),
    @skills.RefreshCatalog,
    { ..input(), refreshing: true, },
  )
  assert_true(duplicate == refreshed)
  assert_true(repeated is None)
}

///|
test "an install marks its entry busy exactly once" {
  let ready = @skills.State::empty()
  let (_, busy, outcome) = ready.handle(
    emit(),
    @skills.Install(market_item()),
    input(),
  )
  assert_true(outcome is None)
  assert_false(busy == ready)

  // A second click while in flight is a no-op.
  let (_, again, _) = busy.handle(
    emit(),
    @skills.Install(market_item()),
    input(),
  )
  assert_true(again == busy)
}

///|
test "a settled install releases its entry and reports the installed record" {
  let ready = @skills.State::empty()
  let (_, busy, _) = ready.handle(
    emit(),
    @skills.Install(market_item()),
    input(),
  )
  let (_, done, outcome) = busy.handle(
    emit(),
    @skills.ActionDone(request=1, result=Ok(Upsert(installed_widget()))),
    input(),
  )
  guard outcome is Some(LibraryChanged(library~, change=Upsert(item))) else {
    fail("a successful install should report the library change")
  }
  assert_true(library == @skills.Host(@interop.ChannelId::Local))
  assert_true(item == installed_widget())

  // A failure surfaces as the page's notice instead, and reports nothing.
  let (_, retried, _) = done.handle(
    emit(),
    @skills.Install(market_item()),
    input(),
  )
  let (_, failed, failure_outcome) = retried.handle(
    emit(),
    @skills.ActionDone(request=2, result=Err("digest mismatch")),
    input(),
  )
  assert_true(failure_outcome is None)
  assert_false(failed == retried)
}

///|
test "a result from another device settles without a local outcome" {
  let ready = @skills.State::empty()
  let (_, busy, _) = ready.handle(
    emit(),
    @skills.Install(market_item()),
    input(library=other_device()),
  )
  let (_, settled, outcome) = busy.handle(
    emit(),
    @skills.ActionDone(request=1, result=Err("digest mismatch")),
    input(),
  )
  // The busy entry is still released — the request is over either way — but
  // the old host's failure never becomes this page's notice.
  assert_true(outcome is None)
  assert_false(settled == busy)
}

///|
test "enable and disable are optimistic only in the pending library and roll back on failure" {
  let library = @skills.Host(@interop.ChannelId::Local)
  for enabled in [true, false] {
    let skill = { ..installed_widget(), enabled, }
    let installed = [skill]
    let env = input(library~, installed~)
    let (_, busy, _) = @skills.State::empty().handle(
      emit(),
      @skills.ToggleEnabled(skill.id),
      env,
    )
    let optimistic = { ..skill, enabled: !enabled, }
    assert_true(busy.effective_installed(library, installed) == [optimistic])
    assert_true(busy.effective_installed(other_device(), installed) == [skill])
    let (_, failed, outcome) = busy.handle(
      emit(),
      @skills.ActionDone(request=1, result=Err("permission denied")),
      env,
    )
    assert_true(outcome is None)
    assert_true(failed.effective_installed(library, installed) == [skill])
  }
}

///|
test "uninstall is keyed by the library id and deduplicated" {
  let installed = [installed_widget()]
  let (_, busy, _) = @skills.State::empty().handle(
    emit(),
    @skills.Uninstall(installed[0]),
    input(installed~),
  )
  let (_, again, _) = busy.handle(
    emit(),
    @skills.Uninstall(installed[0]),
    input(installed~),
  )
  assert_true(again == busy)
}

///|
test "installed skill replies decode, with name falling back to id" {
  let widget = @skills.installation({
    item: {
      id: "acme-widget",
      name: "widget",
      description: "Build widgets fast.",
      source: "acme/widget@1.0.0",
      registry: Some({ module_name: "acme/widget", }),
      builtin: false,
      enabled: true,
    },
    management: Manageable,
    market: Some({
      name: "acme/widget",
      module_name: "acme/widget",
      version: "2.0.0",
      description: "Build widgets fast.",
      author: "acme",
      repository: "https://example.com/acme/widget",
    }),
    installed_version: Some("1.0.0"),
    can_update: true,
  })
  let handmade = @skills.installation({
    installed_version: None,
    item: {
      id: "handmade",
      name: "",
      description: "",
      source: "",
      registry: None,
      builtin: false,
      enabled: true,
    },
    management: ToggleOnly,
    market: None,
    can_update: false,
  })
  assert_eq(widget.id, "acme-widget")
  assert_true(widget.management is Manageable)
  assert_true(widget.market == Some(market_item(version="2.0.0")))
  assert_true(widget.can_update)
  assert_true(handmade.management is ToggleOnly)
  assert_eq(widget.skill.name, "widget")
  guard widget.skill.registry is Some(registry) else {
    fail("expected the installed widget's registry reference")
  }
  assert_eq(registry.module_name, "acme/widget")
  assert_eq(registry.version, "1.0.0")
  assert_eq(handmade.skill.name, "handmade")
  assert_true(handmade.skill.registry is None)
}

///|
test "an install blocks uninstall after a library refresh until completion" {
  let skill = installed_widget()
  let initial = @skills.State::empty()
  let (_, busy, _) = initial.handle(
    emit(),
    @skills.Install(market_item()),
    input(),
  )
  let (_, repeated, _) = initial.handle(
    emit(),
    @skills.Install(market_item()),
    input(),
  )
  assert_true(busy == repeated)
  let refreshed = input(installed=[skill])
  let (_, blocked, _) = busy.handle(emit(), @skills.Uninstall(skill), refreshed)
  assert_true(blocked == busy)
  let completion = @skills.ActionDone(request=1, result=Ok(Upsert(skill)))
  let (_, done, _) = blocked.handle(emit(), completion, refreshed)
  let (_, done_again, _) = blocked.handle(emit(), completion, refreshed)
  assert_true(done == done_again)
  let (_, removing, _) = done.handle(
    emit(),
    @skills.Uninstall(skill),
    refreshed,
  )
  assert_false(removing == done)
}

///|
test "an uninstall retains its source after removal and releases only itself" {
  let skill = installed_widget()
  let initial = @skills.State::empty()
  let before = input(installed=[skill])
  let (_, busy, _) = initial.handle(emit(), @skills.Uninstall(skill), before)
  let (_, repeated, _) = initial.handle(
    emit(),
    @skills.Uninstall(skill),
    before,
  )
  assert_true(busy == repeated)
  // The refreshed library no longer contains the uninstalled skill.
  let (_, blocked, _) = busy.handle(
    emit(),
    @skills.Install(market_item()),
    input(),
  )
  assert_true(blocked == busy)
  let (_, duplicate, _) = blocked.handle(
    emit(),
    @skills.Uninstall(skill),
    input(),
  )
  assert_true(duplicate == busy)
  // An unrelated skill remains actionable, and finishing it cannot release this one.
  let other = market_item(module_name="acme/other")
  let available = { ..input(), available_skills: [market_item(), other], }
  let (_, concurrent, _) = blocked.handle(
    emit(),
    @skills.Install(other),
    available,
  )
  assert_false(concurrent == blocked)
  let (_, other_done, _) = concurrent.handle(
    emit(),
    @skills.ActionDone(
      request=2,
      result=Ok(
        Upsert({
          ..skill,
          id: "acme-other",
          market: Some(other),
          skill: {
            name: "other",
            description: other.description,
            registry: Some(other.registry),
          },
        }),
      ),
    ),
    input(),
  )
  let (_, still_blocked, _) = other_done.handle(
    emit(),
    @skills.Install(market_item()),
    input(),
  )
  assert_true(still_blocked == other_done)
  let (_, retry_other, _) = other_done.handle(
    emit(),
    @skills.Install(other),
    available,
  )
  assert_false(retry_other == other_done)
  let (_, done, outcome) = other_done.handle(
    emit(),
    @skills.ActionDone(request=1, result=Err("cleanup failed")),
    input(),
  )
  assert_true(outcome is None)
  let (_, installing, _) = done.handle(
    emit(),
    @skills.Install(market_item()),
    input(),
  )
  assert_false(installing == done)
}

///|
test "detail navigation preserves library errors without mutating state" {
  let skill = installed_widget()
  let clean = @skills.State::empty()
  let failed = clean.with_library_error("library unreadable")
  for
    msg in [
      @skills.PreviewMarket(market_item()),
      @skills.PreviewInstalled(skill),
    ] {
    let (_, expected, _) = clean.handle(emit(), msg, input())
    let (_, opened, _) = failed.handle(emit(), msg, input())
    let (_, repeated, _) = failed.handle(emit(), msg, input())
    assert_true(opened == expected.with_library_error("library unreadable"))
    assert_true(opened == repeated)
    assert_true(failed == clean.with_library_error("library unreadable"))
  }
}

///|
fn cloud_library(epoch~ : Int32 = 1) -> @skills.Library {
  @skills.Cloud({ token: "ts_A", epoch, })
}

///|
test "Cloud enablement is independent of the update button" {
  let skill = installed_widget(version="0.9.0", can_update=true)
  let env = input(library=cloud_library(), installed=[skill])
  let ready = @skills.State::empty()
  let update = @skills.Update(market_item())
  let toggle = @skills.ToggleEnabled(skill.id)
  for (first, second) in [(update, toggle), (toggle, update)] {
    let (_, busy, _) = ready.handle(emit(), first, env)
    assert_false(busy == ready)
    let (_, next, outcome) = busy.handle(emit(), second, env)
    assert_false(next == busy)
    assert_true(outcome is None)
    assert_true(
      next.effective_installed(env.library, env.installed) ==
      [{ ..skill, enabled: !skill.enabled, }],
    )
  }
}

///|
test "revoking and re-adding a device fences off its outstanding write" {
  let env = input(library=other_device())
  let install = @skills.Install(market_item())
  let (_, busy, _) = @skills.State::empty().handle(emit(), install, env)
  let (_, again, _) = busy.retain_libraries([]).handle(emit(), install, env)
  let change = @skills.Change::Upsert(installed_widget())
  let (_, stale, outcome) = again.handle(
    emit(),
    @skills.ActionDone(request=1, result=Ok(change)),
    env,
  )
  assert_true(stale == again)
  assert_true(outcome is None)
  let (_, done, current) = stale.handle(
    emit(),
    @skills.ActionDone(request=2, result=Ok(change)),
    env,
  )
  assert_true(
    current is Some(LibraryChanged(library~, change=Upsert(_))) &&
    library == env.library,
  )
  let (_, retry, _) = done.handle(emit(), install, env)
  assert_false(retry == done)
}

///|
test "Host and Cloud built-ins offer no enablement, update, or uninstall" {
  let builtin = { ..installed_widget(version="0.9.0"), management: Fixed, }
  for library in [cloud_library(), @skills.Host(@interop.ChannelId::Local)] {
    let env = input(library~, installed=[builtin])
    let ready = @skills.State::empty()
    for
      msg in [
        @skills.ToggleEnabled("acme-widget"),
        @skills.Install(market_item()),
        @skills.Update(market_item()),
        @skills.Uninstall(builtin),
      ] {
      let (_, after, outcome) = ready.handle(emit(), msg, env)
      assert_true(after == ready)
      assert_true(outcome is None)
    }
  }
}

///|
test "Cloud replies cannot cross an account change" {
  let first = input(library=cloud_library(epoch=1))
  let second = input(library=cloud_library(epoch=2))
  let opened = @skills.State::empty().opening(first)
  assert_true(opened.selection() == Some(first.library))
  let (_, busy, _) = opened.handle(
    emit(),
    @skills.Install(market_item()),
    first,
  )
  assert_false(busy == opened)
  let retained = busy.retain_libraries([second.library])
  assert_true(retained.selection() is None)
  let (_, stale, outcome) = retained.handle(
    emit(),
    @skills.ActionDone(request=1, result=Ok(Upsert(installed_widget()))),
    second,
  )
  assert_true(stale == retained)
  assert_true(outcome is None)
}

///|
test "the library switch reports a choice only when it changes the library" {
  let switchable = {
    ..input(),
    choices: [..input().choices, ..input(library=cloud_library()).choices],
  }
  let state = @skills.State::empty()
  let (_, _, chosen) = state.handle(
    emit(),
    @skills.SelectLibrary(cloud_library()),
    switchable,
  )
  assert_true(
    chosen is Some(LibrarySelected(library)) && library == cloud_library(),
  )
  let (_, _, same) = state.handle(
    emit(),
    @skills.SelectLibrary(@skills.Host(@interop.ChannelId::Local)),
    switchable,
  )
  assert_true(same is None)
  let (_, _, fixed) = state.handle(
    emit(),
    @skills.SelectLibrary(cloud_library()),
    input(),
  )
  assert_true(fixed is None)
}
