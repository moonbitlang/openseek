///|
fn installed(version : String) -> @protocol.InstalledSkill {
  {
    id: "widget",
    name: "Widget",
    description: "installed",
    source: "acme/widget@\{version}",
    registry: Some({ module_name: "acme/widget", }),
    builtin: false,
    enabled: false,
  }
}

///|
fn target(version : String) -> @protocol.MarketSkill {
  {
    module_name: "acme/widget",
    name: "Widget",
    version,
    description: "catalog",
    author: "acme",
    repository: "acme/repo",
  }
}

///|
test "replaying an installation uses the refreshed market before or after the commit" {
  let item = installed("1.0.0")
  let stale = @skill_store.installation(
    @skill_store.listing(item, [target("1.0.0")]),
  )
  let change = @skill_store.Change::Upsert(stale)
  for records in [[], [item]] {
    let fresh = @skill_store.inventory(records, [target("2.0.0")], [], None)
    let (items, available) = change.merge(
      fresh.installed.map(@skill_store.installation),
      fresh.available.map(@skill_store.market_skill),
      replay=true,
    )
    assert_true(available.is_empty())
    assert_true(
      items
      is [
        {
          can_update: true,
          market: Some({ registry: { version: "2.0.0", .. }, .. }),
          ..
        },
      ],
    )
    let (_, restored) = @skill_store.Change::Removed(item.id).merge(
      items,
      available,
      replay=false,
    )
    assert_true(restored is [{ registry: { version: "2.0.0", .. }, .. }])
  }
}

///|
test "only strictly newer canonical SemVer enables update" {
  for
    (current, candidate, expected) in [
      ("1.9.0", "1.10.0", true),
      ("1.10.0", "1.9.0", false),
      ("1.0.0", "1.0.0", false),
      ("1.0.0+one", "1.0.0+two", false),
      ("1.0.0-rc.1", "1.0.0", true),
      ("1.0.0", "1.0.0-rc.2", false),
      ("unknown", "1.0.0", false),
      ("1.0.0", "v2.0.0", false),
      ("1.0.0", "invalid", false),
    ] {
    let entry = target(candidate)
    let row = @skill_store.listing(installed(current), [entry])
    assert_eq(row.management, Manageable)
    assert_eq(row.market, Some(entry))
    assert_eq(row.can_update, expected)
  }
}

///|
test "builtin is fixed and a local skill's source cannot claim a registry module" {
  let item = installed("1.0.0")
  let entry = target("2.0.0")
  let handwritten = { ..item, registry: None, }
  let snapshot = @skill_store.inventory([handwritten], [entry], [], None)
  assert_eq(snapshot.available, [entry])
  assert_eq(snapshot.installed[0].management, ToggleOnly)
  assert_eq(snapshot.installed[0].market, None)
  assert_false(snapshot.installed[0].can_update)
  let builtin = @skill_store.listing({ ..item, builtin: true, }, [entry])
  assert_eq(builtin.management, Fixed)
  assert_eq(builtin.market, Some(entry))
  assert_false(builtin.can_update)
}

///|
test "stale catalog retains the matching market entry without offering downgrade" {
  let item = installed("2.0.0")
  let old = target("1.0.0")
  let other = { ..old, module_name: "acme/other", name: " ", }
  let snapshot = @skill_store.inventory(
    [{ ..item, id: "", }, { ..item, name: "", }],
    [other, old, { ..old, module_name: "", }, { ..other, version: "", }],
    [],
    None,
  )
  assert_eq(snapshot.available, [{ ..other, name: other.module_name, }])
  assert_eq(snapshot.installed.length(), 1)
  let row = snapshot.installed[0]
  assert_eq(row.item.name, item.id)
  assert_eq(row.market, Some(old))
  assert_false(row.can_update)
}

///|
test "catalog failure keeps installed skills and builtin errors" {
  let errors : Array[@protocol.BuiltinSkillError] = [
    { registry: { module_name: "acme/other", }, message: "missing", },
  ]
  let item = installed("1.0.0")
  let snapshot = @skill_store.inventory([item], [], errors, Some("offline"))
  assert_eq(snapshot.catalog_error, Some("offline"))
  assert_eq(snapshot.builtin_errors, errors)
  assert_eq(snapshot.installed, [@skill_store.listing(item, [])])
  assert_false(snapshot.installed[0].can_update)
}
