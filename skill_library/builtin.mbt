///|
const BuiltinManifestFile : String = "manifest.json"

///|
let builtin_catalog : ReadOnlyArray[RegistrySkillIdentity] = [
  { module_name: "moonbitlang/typst", },
  { module_name: "moonbitlang/office-cli", },
  { module_name: "moonbit-community/proton", },
]

///|
/// Whether `identity` is one of OpenSeek's built-in skills.
pub fn is_builtin(identity : RegistrySkillIdentity) -> Bool {
  builtin_catalog.contains(identity)
}

///|
fn is_builtin_install(id : String, identity : RegistrySkillIdentity) -> Bool {
  is_builtin(identity) && id == slugify(identity.module_name)
}

///|
/// Whether this installation is managed as an OpenSeek built-in skill. Only the
/// standard library entry for a built-in registry identity is managed.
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
/// encountered while installing or updating them from a bundled distribution.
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
) -> Unit {
  self.errors = self.errors.filter(error => {
    error.registry.module_name != module_name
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
  self.clear_error(module_name=identity.module_name)
  self.errors.push({ registry: identity, message, })
  if on_changed is Some(callback) {
    callback()
  }
}

///|
/// Whether a bundled built-in version should be installed over `installed`.
/// Missing entries are installed; matching versions and newer manual installs
/// are preserved so offline startup sync never downgrades the user's library.
fn should_install_bundled(
  installed_version : String?,
  bundled_version : String,
) -> Bool {
  match installed_version {
    None => true
    Some(current) =>
      if current == bundled_version {
        false
      } else {
        try
          @registry.parse_version(bundled_version).compare(
            @registry.parse_version(current),
          ) >
          0
        catch {
          _ => false
        }
      }
  }
}

///|
fn installed_version(
  skills : Array[InstalledSkill],
  identity : RegistrySkillIdentity,
) -> String? {
  let id = slugify(identity.module_name)
  skills
  .iter()
  .find_first(skill => skill.id == id && skill.registry == Some(identity))
  .bind(skill => skill.source)
  .bind(source => {
    match source.rev_split_once("@") {
      Some((_, version)) => Some(version.to_owned())
      None => None
    }
  })
}

///|
priv struct BundledSkillEntry {
  module_name : String
  version : String
  digest : String
}

///|
async fn load_bundled_manifest(
  bundled_dir : String,
) -> Map[String, BundledSkillEntry] {
  let manifest_path = @path.Path(bundled_dir)
    .join(Path(BuiltinManifestFile))
    .to_string()
  let text = @fs.read_text(manifest_path) catch {
    error =>
      raise SkillsError(
        "cannot read bundled skills manifest \{manifest_path}: \{error}",
      )
  }
  let json = @json.parse(text) catch {
    error =>
      raise SkillsError(
        "invalid bundled skills manifest \{manifest_path}: \{error}",
      )
  }
  guard json is { "skills": Array(items), .. } else {
    raise SkillsError("bundled skills manifest must contain a skills array")
  }
  let entries : Map[String, BundledSkillEntry] = Map([])
  for item in items {
    guard item
      is {
        "module": String(module_name),
        "version": String(version),
        "digest": String(digest),
        ..
      } else {
      raise SkillsError("bundled skills manifest contains a malformed entry")
    }
    let valid_version = try {
      ignore(@registry.parse_version(version))
      true
    } catch {
      _ => false
    }
    guard valid_slug(slugify(module_name)) &&
      valid_version &&
      digest.has_prefix("sha256:") else {
      raise SkillsError(
        "bundled skills manifest contains an invalid entry for \{module_name}",
      )
    }
    guard !entries.contains(module_name) else {
      raise SkillsError(
        "bundled skills manifest lists \{module_name} more than once",
      )
    }
    entries[module_name] = { module_name, version, digest, }
  }
  entries
}

///|
async fn read_bundled_archive(
  bundled_dir : String,
  entry : BundledSkillEntry,
) -> @zip.Archive {
  let filename = "\{slugify(entry.module_name)}.zip"
  let archive_path = @path.Path(bundled_dir).join(Path(filename)).to_string()
  let label = skill_reference(entry.module_name, entry.version)
  let bytes = @fs.read_binary(archive_path) catch {
    error =>
      raise SkillsError("cannot read bundled archive for \{label}: \{error}")
  }
  let actual = "sha256:\{@crypto.bytes_to_hex_string(@crypto.sha256(bytes))}"
  guard actual == entry.digest else {
    raise SkillsError("bundled archive digest mismatch for \{label}")
  }
  @zip.read_all(
    bytes,
    limits=archive_limits(bytes.length()),
    cancelled=@async.is_being_cancelled,
  ) catch {
    error =>
      raise SkillsError("cannot decode bundled archive for \{label}: \{error}")
  }
}

///|
/// Install a registry skill and clear any recorded built-in sync failure for
/// that skill before `on_committed` runs.
pub async fn BuiltinSkills::install(
  self : BuiltinSkills,
  module_name~ : String,
  version~ : String,
  registry~ : String = DefaultRegistry,
  library_dir? : String,
  on_committed? : () -> Unit,
) -> InstalledSkill {
  let library_dir = resolve_library_dir(library_dir)
  install_skill_impl(module_name~, version~, registry~, library_dir~, on_committed=() => {
    self.clear_error(module_name~)
    if on_committed is Some(callback) {
      callback()
    }
  })
}

///|
async fn BuiltinSkills::sync_entry(
  self : BuiltinSkills,
  identity : RegistrySkillIdentity,
  manifest : Map[String, BundledSkillEntry],
  before : Array[InstalledSkill],
  bundled_dir : String,
  library_dir : String,
  on_changed : (() -> Unit)?,
) -> Unit {
  let mut target_version : String? = None
  try {
    guard manifest.get(identity.module_name) is Some(entry) else {
      raise SkillsError("built-in skill is missing from the bundled manifest")
    }
    target_version = Some(entry.version)
    if !should_install_bundled(
        installed_version(before, identity),
        entry.version,
      ) {
      self.clear_error(module_name=identity.module_name)
      return
    }
    let archive = read_bundled_archive(bundled_dir, entry)
    ignore(
      install_archive(
        module_name=identity.module_name,
        version=entry.version,
        archive~,
        digest=entry.digest,
        library_dir~,
        mode=IfBundledNewer,
        on_committed=() => {
          self.clear_error(module_name=identity.module_name)
          if on_changed is Some(callback) {
            callback()
          }
        },
      ),
    )
  } catch {
    error => {
      let already_satisfied = match target_version {
        Some(version) => {
          let current = installed_skills(library_dir~) catch { _ => [] }
          !should_install_bundled(installed_version(current, identity), version)
        }
        None => false
      }
      if already_satisfied {
        self.clear_error(module_name=identity.module_name)
      } else {
        self.record_error(identity, error, on_changed)
      }
    }
  }
}

///|
/// Synchronize built-in skills offline from a bundled `builtin-skills`
/// directory into the local library. Existing disabled states are preserved,
/// and newer versions installed manually from the registry are never
/// downgraded. `on_changed` fires on both committed updates and newly recorded
/// sync errors so UI hosts can invalidate their view.
pub async fn BuiltinSkills::sync(
  self : BuiltinSkills,
  bundled_dir~ : String,
  library_dir? : String,
  on_changed? : () -> Unit,
) -> Unit {
  guard !self.entries.is_empty() else { return }
  let (library_dir, before, manifest) = try {
    let dir = resolve_library_dir(library_dir)
    (dir, installed_skills(library_dir=dir), load_bundled_manifest(bundled_dir))
  } catch {
    error => {
      for identity in self.entries {
        self.record_error(identity, error, on_changed)
      }
      return
    }
  }
  for identity in self.entries {
    self.sync_entry(
      identity, manifest, before, bundled_dir, library_dir, on_changed,
    )
  }
}
