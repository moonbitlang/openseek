///|
pub(all) suberror SkillReplyError {
  SkillReplyError(String)
}

///|
impl Show for SkillReplyError with fn output(self, logger) {
  match self {
    SkillReplyError(message) => logger.write_string(message)
  }
}

///|
#derive(Debug, Eq)
pub(all) struct RegistryRef {
  module_name : String
  version : String
}

///|
pub fn RegistryRef::label(self : RegistryRef) -> String {
  "\{self.module_name}@\{self.version}"
}

///|
/// Catalog skills always have a RegistryRef. A library can also contain
/// hand-written skills, so its registry reference is optional.
#derive(Debug, Eq)
pub(all) struct Skill[R] {
  name : String
  description : String
  registry : R
}

///|
#derive(Debug, Eq)
pub(all) struct Installation {
  id : String
  skill : Skill[RegistryRef?]
  enabled : Bool
  management : @protocol.SkillManagement
  market : Skill[RegistryRef]?
  can_update : Bool
}

///|
pub fn Installation::identity(self : Installation) -> String? {
  self.skill.registry.map(registry => registry.module_name)
}

///|
pub fn Skill::title(self : Skill[RegistryRef?]) -> String {
  match self.registry {
    Some(registry) => registry.label()
    None => self.name
  }
}

///|
pub fn Skill::matches(self : Skill[RegistryRef?], query : String) -> Bool {
  let query = query.trim().to_lower()
  query.is_empty() ||
  self.name.to_lower().contains(query) ||
  self.description.to_lower().contains(query) ||
  self.title().to_lower().contains(query)
}

///|
pub fn Skill::for_display(self : Skill[RegistryRef]) -> Skill[RegistryRef?] {
  {
    name: self.name,
    description: self.description,
    registry: Some(self.registry),
  }
}

///|
pub fn market_skill(entry : @protocol.MarketSkill) -> Skill[RegistryRef] {
  {
    name: if entry.name.is_blank() {
      entry.module_name
    } else {
      entry.name
    },
    description: entry.description,
    registry: { module_name: entry.module_name, version: entry.version, },
  }
}

///|
pub fn installation(
  listing : @protocol.SkillListing,
) -> Installation raise SkillReplyError {
  let entry = listing.item
  guard !entry.id.is_empty() else {
    raise SkillReplyError("Missing installed skill id")
  }
  {
    id: entry.id,
    skill: {
      name: if entry.name.is_blank() {
        entry.id
      } else {
        entry.name
      },
      description: entry.description,
      registry: match (entry.registry, listing.installed_version) {
        (Some({ module_name, }), Some(version)) =>
          Some({ module_name, version, })
        _ => None
      },
    },
    enabled: entry.enabled,
    management: listing.management,
    market: listing.market.map(market_skill),
    can_update: listing.can_update,
  }
}
