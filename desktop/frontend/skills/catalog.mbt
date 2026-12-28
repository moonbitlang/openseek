// Projection of typed host skill-market replies into the rows the page draws.
// The installed library is the one skills fact the rest of the app shares —
// the composer's `$` completion reads the same list — so its item type lives
// here beside the page that manages it.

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
/// One installable entry of the registry catalog, as the host reports it.
#derive(Debug, Eq)
pub(all) struct MarketItem {
  // Skill display name, matching SKILL.md frontmatter when supplied.
  name : String
  module_name : String
  version : String
  description : String
  author : String
  repository : String
}

///|
/// One entry of the local skills library.
#derive(Debug, Eq)
pub(all) struct InstalledRegistry {
  module_name : String
  version : String?
}

///|
#derive(Debug, Eq)
pub(all) struct InstalledItem {
  // The library entry — the key `skill_uninstall` takes.
  id : String
  // Display name from SKILL.md frontmatter.
  name : String
  description : String
  // `owner/name@version` from the standalone installation record, or "".
  source : String
  registry : InstalledRegistry?
  // Whether the library advertises this entry to new sessions. Disabled
  // entries stay listed and previewable, and new installs default to enabled.
  enabled : Bool
  builtin : Bool
}

///|
/// The source label a catalog entry would carry once installed — the link
/// between a catalog row and the installed list.
fn source_label(item : MarketItem) -> String {
  "\{item.module_name}@\{item.version}"
}

///|
/// Project a `skills_catalog` reply. The native catalog adapter has already
/// removed malformed registry rows before constructing this value.
fn catalog_from_reply(
  reply : @protocol.SkillsCatalogReply,
) -> Array[MarketItem] raise SkillReplyError {
  let entries = match reply {
    SkillsCatalog(skills) => skills
    SkillsCatalogError(message) => raise SkillReplyError(message)
  }
  let items : Array[MarketItem] = []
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
      module_name: entry.module_name,
      version: entry.version,
      description: entry.description,
      author: entry.author,
      repository: entry.repository,
    })
  }
  items
}

///|
/// Project a `skills_installed` reply.
pub fn installed_from_reply(
  reply : @protocol.InstalledSkillsReply,
) -> Array[InstalledItem] raise SkillReplyError {
  let entries = match reply {
    InstalledSkills(skills, ..) => skills
    InstalledSkillsError(message) => raise SkillReplyError(message)
  }
  let items : Array[InstalledItem] = []
  for entry in entries {
    guard !entry.id.is_empty() else { continue }
    items.push({
      id: entry.id,
      name: if entry.name.is_blank() {
        entry.id
      } else {
        entry.name
      },
      description: entry.description,
      source: entry.source,
      registry: entry.registry.map(identity => {
        let module_name = identity.module_name
        let version = match entry.source.strip_prefix("\{module_name}@") {
          Some(value) if !value.is_empty() => Some(value.to_owned())
          _ => None
        }
        { module_name, version, }
      }),
      enabled: entry.enabled,
      builtin: entry.builtin,
    })
  }
  items
}

///|
fn MarketItem::author_or_module(self : MarketItem) -> String {
  if self.author.is_blank() {
    self.module_name
  } else {
    self.author
  }
}

///|
fn MarketItem::identity(self : MarketItem) -> String {
  self.module_name
}

///|
fn InstalledItem::identity(self : InstalledItem) -> String? {
  self.registry.map(source => source.module_name)
}
