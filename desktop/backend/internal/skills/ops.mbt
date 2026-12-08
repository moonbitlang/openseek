// The Desktop skill ops: thin protocol adapter over `skill_library`.
// Pure request/response — none of this touches the engine pump. A skill
// installed here is advertised to conversations whose engine sessions are
// created afterwards; running conversations keep the prompt they started with.
// Every failure returns inside the reply.

///|
pub async fn catalog() -> @protocol.SkillsCatalogReply {
  let skills = @skill_library.fetch_catalog() catch {
    error => return SkillsCatalogError("\{error}")
  }
  SkillsCatalog(
    [
      for skill in skills => {
        {
          name: skill.name,
          module_name: skill.module_name,
          version: skill.version,
          description: skill.description,
          author: skill.author,
          repository: skill.repository.unwrap_or(""),
        }
      }
    ],
  )
}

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
fn resolve_library(library_dir : String?) -> @skill_library.SkillLibrary raise {
  match library_dir {
    Some(dir) => SkillLibrary(dir)
    None => @skill_library.SkillLibrary::global()
  }
}

///|
/// The SKILL.md of a skill already in the library.
pub async fn installed_content(
  payload : @protocol.UninstallSkillPayload,
  library_dir? : String,
) -> @protocol.SkillContentReply {
  let content = resolve_library(library_dir).read_content(payload.id) catch {
    error => return SkillContentError("\{error}")
  }
  SkillContent(content)
}

///|
/// Install a registry skill. A successful manual install also clears that
/// skill's built-in sync failure before `on_committed` notifies clients.
pub async fn install(
  builtins : @skill_library.BuiltinSkills?,
  payload : @protocol.InstallSkillPayload,
  on_committed : () -> Unit,
  library_dir? : String,
) -> @protocol.InstallSkillReply {
  let installed = match builtins {
    Some(builtins) =>
      builtins.install(
        module_name=payload.module_name,
        version=payload.version,
        on_committed~,
      ) catch {
        error => return SkillInstallError("\{error}")
      }
    None =>
      resolve_library(library_dir).install(
        module_name=payload.module_name,
        version=payload.version,
        on_committed~,
      ) catch {
        error => return SkillInstallError("\{error}")
      }
  }
  SkillInstalled(to_protocol_skill(installed))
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
    builtin: skill.is_builtin(),
    registry: skill.registry.map(registry => {
      module_name: registry.module_name,
    }),
  }
}

///|
/// The library's skills, with every built-in skill that failed to sync.
pub async fn installed(
  builtins : @skill_library.BuiltinSkills?,
  library_dir? : String,
) -> @protocol.InstalledSkillsReply {
  let skills = resolve_library(library_dir).installed() catch {
    error => return InstalledSkillsError("\{error}")
  }
  InstalledSkills(
    [
      for skill in skills => to_protocol_skill(skill)
    ],
    builtin_errors=match builtins {
      Some(builtins) =>
        builtins
        .errors()
        .map(error => {
          registry: { module_name: error.registry.module_name, },
          message: error.message,
        })
      None => []
    },
  )
}

///|
pub async fn uninstall(
  payload : @protocol.UninstallSkillPayload,
  on_committed : () -> Unit,
  library_dir? : String,
) -> @protocol.UninstallSkillReply {
  resolve_library(library_dir).uninstall(payload.id, on_committed~) catch {
    error => return SkillUninstallError("\{error}")
  }
  SkillUninstalled
}

///|
pub async fn set_enabled(
  payload : @protocol.SetSkillEnabledPayload,
  on_committed : () -> Unit,
  library_dir? : String,
) -> @protocol.SetSkillEnabledReply {
  resolve_library(library_dir).set_enabled(
    payload.id,
    enabled=payload.enabled,
    on_committed~,
  ) catch {
    error => return SkillEnabledError("\{error}")
  }
  SkillEnabledSet
}
