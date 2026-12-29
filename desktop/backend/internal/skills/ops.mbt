// The Desktop skill ops: thin protocol adapter over `skill_library`.
// Mutation callbacks publish commits without touching the engine pump. A skill
// installed here is advertised to conversations whose engine sessions are
// created afterwards; running conversations keep the prompt they started with.
// Every failure returns inside the reply.

///|
/// The SKILL.md of a registry skill, before it is installed.
pub async fn content(
  payload : @protocol.InstallSkillPayload,
) -> @protocol.SkillContentReply {
  let content = @skill_library.fetch_skill_content(
    module_name=payload.module_name,
    version=payload.version,
  ) catch {
    error => return SkillContentError("\{error}")
  }
  SkillContent(content)
}

///|
fn resolve_library(
  library_dir : String?,
  builtin_dir : String?,
) -> @skill_library.SkillLibrary {
  match library_dir {
    Some(dir) => SkillLibrary(root=dir, builtin_dir?)
    None => @skill_library.SkillLibrary::global(builtin_dir?)
  }
}

///|
/// The SKILL.md of a skill already in the library.
pub async fn installed_content(
  payload : @protocol.UninstallSkillPayload,
  library_dir? : String,
  builtin_dir? : String,
) -> @protocol.SkillContentReply {
  let content = resolve_library(library_dir, builtin_dir).read_content(
    payload.id,
  ) catch {
    error => return SkillContentError("\{error}")
  }
  SkillContent(content)
}

///|
/// Install a registry skill.
pub async fn install(
  catalog : Catalog,
  payload : @protocol.InstallSkillPayload,
  on_committed : (@protocol.SkillChange) -> Unit,
  library_dir? : String,
  builtin_dir? : String,
) -> @protocol.SkillListingReply {
  let listing = (skill : @skill_library.InstalledSkill) => {
    @skill_store.listing(to_protocol_skill(skill), catalog.market())
  }
  let installed = resolve_library(library_dir, builtin_dir).install(
    module_name=payload.module_name,
    version=payload.version,
    on_committed=skill => on_committed(Upsert(listing(skill))),
  ) catch {
    error => return ListingError("\{error}")
  }
  Listed(listing(installed))
}

///|
fn to_protocol_skill(
  skill : @skill_library.InstalledSkill,
) -> @protocol.InstalledSkill {
  {
    id: skill.id,
    name: skill.name,
    description: skill.description,
    source: skill.source.unwrap_or(""),
    enabled: skill.enabled,
    builtin: skill.builtin,
    registry: skill.registry.map(registry => {
      module_name: registry.module_name,
    }),
  }
}

///|
/// The library's skills, combining read-only bundled built-ins with user entries.
pub async fn inventory(
  catalog : Catalog,
  refresh~ : Bool,
  library_dir? : String,
  builtin_dir? : String,
) -> @protocol.SkillInventoryReply {
  let snapshot = catalog.load(refresh~)
  let skills = resolve_library(library_dir, builtin_dir).installed() catch {
    error => return InventoryError("\{error}")
  }
  Inventory(
    @skill_store.inventory(
      skills.map(to_protocol_skill),
      snapshot.market,
      [],
      snapshot.error,
    ),
  )
}

///|
pub async fn uninstall(
  payload : @protocol.UninstallSkillPayload,
  on_committed : (@protocol.SkillChange) -> Unit,
  library_dir? : String,
  builtin_dir? : String,
) -> @protocol.UninstallSkillReply {
  resolve_library(library_dir, builtin_dir).uninstall(payload.id, on_committed=() => {
    on_committed(Removed(payload.id))
  }) catch {
    error => return SkillUninstallError("\{error}")
  }
  SkillUninstalled
}

///|
pub async fn set_enabled(
  payload : @protocol.SetSkillEnabledPayload,
  on_committed : (@protocol.SkillChange) -> Unit,
  library_dir? : String,
  builtin_dir? : String,
) -> @protocol.SetSkillEnabledReply {
  resolve_library(library_dir, builtin_dir).set_enabled(
    payload.id,
    enabled=payload.enabled,
    on_committed=() => {
      on_committed(EnabledChanged(id=payload.id, enabled=payload.enabled))
    },
  ) catch {
    error => return SkillEnabledError("\{error}")
  }
  SkillEnabledSet
}
