///|
pub suberror SkillReplyError {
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
fn RegistryRef::label(self : RegistryRef) -> String {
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
  builtin : Bool
}

///|
fn Installation::identity(self : Installation) -> String? {
  self.skill.registry.map(registry => registry.module_name)
}

///|
fn Skill::title(self : Skill[RegistryRef?]) -> String {
  match self.registry {
    Some(registry) => registry.label()
    None => self.name
  }
}

///|
fn Skill::matches(self : Skill[RegistryRef?], query : String) -> Bool {
  let query = query.trim().to_lower()
  query.is_empty() ||
  self.name.to_lower().contains(query) ||
  self.description.to_lower().contains(query) ||
  self.title().to_lower().contains(query)
}

///|
fn Skill::for_display(self : Skill[RegistryRef]) -> Skill[RegistryRef?] {
  {
    name: self.name,
    description: self.description,
    registry: Some(self.registry),
  }
}

///|
fn catalog_from_reply(
  reply : @protocol.SkillsCatalogReply,
) -> Array[Skill[RegistryRef]] raise SkillReplyError {
  let entries = match reply {
    SkillsCatalog(skills) => skills
    SkillsCatalogError(message) => raise SkillReplyError(message)
  }
  let items : Array[Skill[RegistryRef]] = []
  for entry in entries {
    guard !entry.module_name.is_empty() && !entry.version.is_empty() else {
      continue
    }
    items.push({
      name: if entry.name.is_blank() {
        entry.module_name
      } else {
        entry.name
      },
      description: entry.description,
      registry: { module_name: entry.module_name, version: entry.version, },
    })
  }
  items
}

///|
fn installed_registry(
  entry : @protocol.InstalledSkill,
) -> RegistryRef? raise SkillReplyError {
  guard entry.registry is Some({ module_name, }) else { return None }
  guard entry.source.strip_prefix("\{module_name}@") is Some(version) &&
    !version.is_empty() else {
    raise SkillReplyError(
      "Invalid registry source for installed skill \{entry.id}",
    )
  }
  Some({ module_name, version: version.to_owned(), })
}

///|
pub fn installed_from_reply(
  reply : @protocol.InstalledSkillsReply,
) -> Array[Installation] raise SkillReplyError {
  let entries = match reply {
    InstalledSkills(skills, ..) => skills
    InstalledSkillsError(message) => raise SkillReplyError(message)
  }
  let items : Array[Installation] = []
  for entry in entries {
    guard !entry.id.is_empty() else { continue }
    items.push({
      id: entry.id,
      skill: {
        name: if entry.name.is_blank() {
          entry.id
        } else {
          entry.name
        },
        description: entry.description,
        registry: installed_registry(entry),
      },
      enabled: entry.enabled,
      builtin: entry.builtin,
    })
  }
  items
}
