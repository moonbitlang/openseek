///|
fn catalog_index(
  market : Array[@protocol.MarketSkill],
) -> Map[String, @protocol.MarketSkill] {
  let catalog = Map([])
  for entry in market {
    guard !entry.module_name.is_empty() && !entry.version.is_empty() else {
      continue
    }
    catalog[entry.module_name] = if entry.name.is_blank() {
      { ..entry, name: entry.module_name, }
    } else {
      entry
    }
  }
  catalog
}

///|
fn canonical_version(version : String) -> @semver.SemVer? {
  guard @semver.try_parse(version) is Ok(parsed) &&
    parsed.to_string() == version else {
    return None
  }
  Some(parsed)
}

///|
fn installed_version(item : @protocol.InstalledSkill) -> String? {
  guard item.registry is Some(registry) &&
    item.source.strip_prefix("\{registry.module_name}@") is Some(version) &&
    !version.is_empty() else {
    return None
  }
  Some(version.to_owned())
}

///|
fn newer_target(version : String, target : String) -> Bool {
  guard canonical_version(version) is Some(current) &&
    canonical_version(target) is Some(candidate) else {
    return false
  }
  candidate.compare(current) > 0
}

///|
fn indexed_listing(
  item : @protocol.InstalledSkill,
  catalog : Map[String, @protocol.MarketSkill],
) -> @protocol.SkillListing {
  let market = item.registry.bind(registry => catalog.get(registry.module_name))
  let version = installed_version(item)
  let management : @protocol.SkillManagement = match
    (item.builtin, item.registry) {
    (true, _) => Fixed
    (false, None) => ToggleOnly
    (false, Some(_)) => Manageable
  }
  {
    item: if item.name.is_blank() {
      { ..item, name: item.id, }
    } else {
      item
    },
    management,
    market,
    installed_version: version,
    can_update: management is Manageable &&
    version is Some(current) &&
    market is Some(target) &&
    newer_target(current, target.version),
  }
}

///|
pub fn listing(
  item : @protocol.InstalledSkill,
  market : Array[@protocol.MarketSkill],
) -> @protocol.SkillListing {
  indexed_listing(item, catalog_index(market))
}

///|
pub fn inventory(
  items : Array[@protocol.InstalledSkill],
  market : Array[@protocol.MarketSkill],
  builtin_errors : Array[@protocol.BuiltinSkillError],
  catalog_error : String?,
) -> @protocol.SkillInventory {
  let catalog = catalog_index(market)
  let installed = []
  let modules : Set[String] = Set([])
  for item in items {
    guard !item.id.is_empty() else { continue }
    let row = indexed_listing(item, catalog)
    installed.push(row)
    if row.market is Some(entry) {
      modules.insert(entry.module_name)
    }
  }
  let available = catalog
    .values()
    .filter(entry => !modules.contains(entry.module_name))
    .collect()
  { installed, available, builtin_errors, catalog_error, }
}
