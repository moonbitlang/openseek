///|
test "skills.changed transports exactly one typed change" {
  let item : @protocol.InstalledSkill = {
    id: "office",
    name: "office-cli",
    description: "",
    source: "local",
    registry: None,
    builtin: false,
    enabled: true,
  }
  let listing : @protocol.SkillListing = {
    item,
    management: Fixed,
    market: None,
    installed_version: None,
    can_update: false,
  }
  let cases : Array[(@protocol.SkillChange, Json)] = [
    (
      Upsert(listing),
      {
        "kind": "upsert",
        "item": {
          "item": item.to_json(),
          "management": "fixed",
          "can_update": false,
        },
      },
    ),
    (Removed(item.id), { "kind": "removed", "id": item.id }),
    (
      EnabledChanged(id=item.id, enabled=false),
      { "kind": "enabled", "id": item.id, "enabled": false },
    ),
  ]
  for (change, params) in cases {
    let event = @protocol.Notification::SkillsChanged(change)
    assert_eq(event.wire_name(), "skills.changed")
    assert_eq(event.params(), params)
    guard @protocol.Notification::from_wire("skills.changed", params)
      is Some(SkillsChanged(decoded)) else {
      fail("expected skill change")
    }
    assert_eq(decoded, change)
  }
}

///|
test "skills.changed drops empty, malformed and mixed changes" {
  let invalid : Array[Json] = [
    null,
    Json::empty_object(),
    { "kind": "unknown", "id": "office" },
    { "kind": "upsert", "item": { "id": "office" } },
    { "kind": "removed", "id": null },
    { "kind": "removed", "id": "office", "enabled": true },
    { "kind": "enabled", "id": "office" },
    { "kind": "enabled", "id": "office", "enabled": "false" },
  ]
  for params in invalid {
    assert_true(
      @protocol.Notification::from_wire("skills.changed", params) is None,
    )
  }
}
