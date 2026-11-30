///|
let builtin_catalog : ReadOnlyArray[RegistrySkillIdentity] = [
  { module_name: "moonbitlang/typst", package_path: "", },
  { module_name: "moonbitlang/office-cli", package_path: "", },
]

///|
/// Whether `identity` is one of OpenSeek's registry-synced built-in skills.
pub fn is_builtin(identity : RegistrySkillIdentity) -> Bool {
  builtin_catalog.contains(identity)
}

///|
fn is_builtin_install(id : String, identity : RegistrySkillIdentity) -> Bool {
  is_builtin(identity) && id == slugify(identity.module_name)
}

///|
/// Whether this installation is managed by built-in sync. Only the standard
/// library entry for a built-in registry identity is managed.
pub fn InstalledSkill::is_builtin(self : InstalledSkill) -> Bool {
  self.registry is Some(identity) && is_builtin_install(self.id, identity)
}

///|
/// A recorded sync failure for one built-in skill.
#derive(Eq, Debug)
pub(all) struct BuiltinSkillError {
  /// The built-in skill that failed to sync.
  registry : RegistrySkillIdentity
  /// Human-readable reason for the failure.
  message : String
}

///|
/// Tracks the built-in skills managed by an OpenSeek host and any sync errors
/// encountered while installing or updating them.
struct BuiltinSkills {
  entries : Array[RegistrySkillIdentity]
  mut errors : Array[BuiltinSkillError]
}

///|
/// Create a built-in skills tracker for OpenSeek's default built-in catalog.
pub fn BuiltinSkills::BuiltinSkills() -> BuiltinSkills {
  { entries: builtin_catalog.iter().collect(), errors: [], }
}

///|
/// Current built-in sync failures (copy).
pub fn BuiltinSkills::errors(self : BuiltinSkills) -> Array[BuiltinSkillError] {
  self.errors.copy()
}

///|
fn BuiltinSkills::clear_error(
  self : BuiltinSkills,
  module_name~ : String,
  package_path~ : String,
) -> Unit {
  self.errors = self.errors.filter(error => {
    error.registry.module_name != module_name ||
    error.registry.package_path != package_path
  })
}

///|
fn BuiltinSkills::record_error(
  self : BuiltinSkills,
  identity : RegistrySkillIdentity,
  error : Error,
  on_changed : (() -> Unit)?,
) -> Unit {
  let message = "\{error}"
  self.clear_error(
    module_name=identity.module_name,
    package_path=identity.package_path,
  )
  self.errors.push({ registry: identity, message, })
  if on_changed is Some(callback) {
    callback()
  }
}

///|
fn installed_source(
  skills : Array[InstalledSkill],
  identity : RegistrySkillIdentity,
) -> String? {
  let id = slugify(identity.module_name)
  skills
  .iter()
  .find_first(skill => skill.id == id && skill.registry == Some(identity))
  .bind(skill => skill.source)
}

///|
/// Install a registry skill and clear any recorded built-in sync failure for
/// that skill before `on_committed` runs.
pub async fn BuiltinSkills::install(
  self : BuiltinSkills,
  module_name~ : String,
  version~ : String,
  package_path~ : String,
  registry~ : String = DefaultRegistry,
  library_dir? : String,
  on_committed? : () -> Unit,
) -> InstalledSkill {
  let library_dir = resolve_library_dir(library_dir)
  install_skill_impl(
    module_name~,
    version~,
    package_path~,
    registry~,
    library_dir~,
    on_committed=() => {
      self.clear_error(module_name~, package_path~)
      if on_committed is Some(callback) {
        callback()
      }
    },
  ).unwrap()
}

///|
/// Run one built-in skills sync pass and return the number of committed
/// installs or updates. `on_changed` fires on both committed updates and newly
/// recorded sync errors so UI hosts can invalidate their view.
pub async fn BuiltinSkills::sync(
  self : BuiltinSkills,
  registry~ : String = DefaultRegistry,
  library_dir? : String,
  on_changed? : () -> Unit,
) -> Int32 {
  guard !self.entries.is_empty() else { return 0 }
  let library_dir = match library_dir {
    Some(dir) => dir
    None =>
      library_dir_from_env() catch {
        error => {
          for identity in self.entries {
            self.record_error(identity, error, on_changed)
          }
          return 0
        }
      }
  }
  let before = installed_skills(library_dir~) catch {
    error => {
      for identity in self.entries {
        self.record_error(identity, error, on_changed)
      }
      return 0
    }
  }
  let catalog = fetch_catalog(registry~) catch {
    error => {
      let current = installed_skills(library_dir~) catch { _ => before }
      for identity in self.entries {
        if installed_source(current, identity) ==
          installed_source(before, identity) {
          self.record_error(identity, error, on_changed)
        }
      }
      return 0
    }
  }
  let mut committed = 0
  for identity in self.entries {
    let expected = installed_source(before, identity)
    try {
      guard catalog
        .iter()
        .find_first(skill => {
          skill.module_name == identity.module_name &&
          skill.package_path == identity.package_path
        })
        is Some(skill) else {
        raise SkillsError("built-in skill is missing from the registry catalog")
      }
      let desired = source_label(
        skill.module_name,
        skill.version,
        skill.package_path,
      )
      if expected == Some(desired) {
        self.clear_error(
          module_name=identity.module_name,
          package_path=identity.package_path,
        )
        continue
      }
      ignore(
        install_skill_impl(
          module_name=identity.module_name,
          version=skill.version,
          package_path=identity.package_path,
          registry~,
          library_dir~,
          mode=IfUnchanged(expected),
          on_committed=() => {
            self.clear_error(
              module_name=identity.module_name,
              package_path=identity.package_path,
            )
            committed += 1
            if on_changed is Some(callback) {
              callback()
            }
          },
        ),
      )
    } catch {
      error => {
        let current = installed_skills(library_dir~) catch { _ => before }
        if installed_source(current, identity) == expected {
          self.record_error(identity, error, on_changed)
        }
      }
    }
  }
  committed
}
