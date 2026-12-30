///|
test "inventory request and management tags use the host wire vocabulary" {
  let query : @protocol.SkillInventoryQuery = @json.from_json({
    "refresh": true,
  })
  assert_true(query.refresh)
  assert_eq(Json(query), { "refresh": true })
  let tags : Array[(@protocol.SkillManagement, Json)] = [
    (Fixed, "fixed"),
    (ToggleOnly, "toggle"),
    (Manageable, "manage"),
  ]
  for (value, tag) in tags {
    assert_eq(Json(value), tag)
    assert_eq(@json.from_json(tag), value)
  }
  try {
    let _ : @protocol.SkillManagement = @json.from_json("unknown")
  } catch {
    JsonDecodeError(_) => ()
  } noraise {
    _ => fail("unknown management mode must not grant any permissions")
  }
}

///|
test "inventory and install carry the same processed listing" {
  let item : @protocol.InstalledSkill = {
    id: "test",
    name: "test",
    description: "",
    source: "acme/test@1.0.0",
    registry: Some({ module_name: "acme/test", }),
    builtin: false,
    enabled: true,
  }
  let market : @protocol.MarketSkill = {
    module_name: "acme/test",
    name: "test",
    version: "2.0.0",
    description: "",
    author: "acme",
    repository: "",
  }
  let listing : @protocol.SkillListing = {
    item,
    management: Manageable,
    market: Some(market),
    installed_version: Some("1.0.0"),
    can_update: true,
  }
  let wire : Json = {
    "item": item.to_json(),
    "management": "manage",
    "market": market.to_json(),
    "installed_version": "1.0.0",
    "can_update": true,
  }
  let install : @protocol.SkillListingReply = Listed(listing)
  assert_eq(install.to_json(), { "installed": wire })
  assert_eq(@json.from_json(install.to_json()), install)
  let reply : @protocol.SkillInventoryReply = Inventory({
    installed: [listing],
    available: [],
    builtin_errors: [],
    catalog_error: None,
  })
  assert_eq(reply.to_json(), {
    "installed": [wire],
    "available": [],
    "builtin_errors": [],
  })
  assert_eq(@json.from_json(reply.to_json()), reply)
}

///|
test "catalog failure preserves the inventory unlike a command failure" {
  let partial : Json = {
    "installed": [],
    "available": [],
    "builtin_errors": [],
    "catalog_error": "offline",
  }
  let reply : @protocol.SkillInventoryReply = @json.from_json(partial)
  assert_true(reply is Inventory({ catalog_error: Some("offline"), .. }))
  assert_eq(reply.to_json(), partial)
  let failure : Json = { "error": "unavailable" }
  let inventory : @protocol.SkillInventoryReply = @json.from_json(failure)
  let install : @protocol.SkillListingReply = @json.from_json(failure)
  assert_eq(inventory, InventoryError("unavailable"))
  assert_eq(install, ListingError("unavailable"))
  assert_eq(inventory.to_json(), failure)
  assert_eq(install.to_json(), failure)
}
