// The local skills library: installing a registry skill archive into the
// engine's global skills directory, listing what is there, and removing what
// OpenSeek installed. The directory layout deliberately mirrors the engine's
// `agent_skill` discovery (`<name>/SKILL.md` directories, here with the
// archive's supporting files beside the SKILL.md), and names come from the
// engine's own frontmatter parser, so hosts show the names the model will see.
// Entries parked under `.disabled` are also listed, which the engine's
// one-level discovery does not advertise.

///|
/// The provenance marker written next to an installed SKILL.md. The engine's
/// discovery only reads `<name>/SKILL.md`, so the sidecar never leaks into
/// prompts; its presence is what makes an entry ours to overwrite or
/// uninstall.
const SidecarFile = ".mooncakes.json"

///|
/// Registry coordinates identifying a skill independently of its version.
#derive(Eq, Debug)
pub(all) struct RegistrySkillIdentity {
  /// Owner/name skill identity (e.g. `moonbitlang/typst`).
  module_name : String
}

///|
/// One entry of the local skills library.
pub struct InstalledSkill {
  /// The library directory name — the key uninstall/enable take.
  id : String
  /// Display name from SKILL.md frontmatter, falling back to `id`.
  name : String
  /// One-line description from SKILL.md frontmatter.
  description : String
  /// `owner/name@version` from the standalone installation record, if present.
  source : String?
  /// Registry identity from the standalone installation record, if present.
  registry : RegistrySkillIdentity?
  /// Whether this skill sits live in the library (`true`) or under `.disabled` (`false`).
  enabled : Bool
  /// Whether this entry is served from the read-only bundled built-ins directory.
  builtin : Bool
}

///|
priv struct InstalledSource {
  label : String
  registry : RegistrySkillIdentity
}

///|
fn env_var(name : String) -> String? {
  guard @env.get_env_var(name) is Some(value) else { return None }
  let value = value.trim().to_owned()
  if value.is_empty() {
    None
  } else {
    Some(value)
  }
}

///|
/// Where the global library lives: `OPENSEEK_GLOBAL_SKILLS_DIR`, else the
/// user's home directory (`USERPROFILE` on Windows, `HOME` elsewhere) plus
/// `/.openseek/skills`; `None` when neither is set. Hosts hand this same
/// directory to every engine they spawn, so installs land where the engine
/// reads.
pub fn global_library_dir() -> String? {
  if env_var("OPENSEEK_GLOBAL_SKILLS_DIR") is Some(dir) {
    return Some(dir)
  }
  let home = if @async.platform is Windows &&
    env_var("USERPROFILE") is Some(dir) {
    Some(dir)
  } else {
    env_var("HOME")
  }
  home.map(dir => @path.Path(dir).join(Path(".openseek/skills")).to_string())
}

///|
/// Whether `name` is a safe single path segment for the library — lowercase
/// `[a-z0-9-]`, at most 64 chars. `slugify` produces these; the check is a
/// final guard that the derived slug is non-empty and in range before it
/// becomes a directory name, so registry data can never path-escape the
/// library.
fn valid_slug(name : String) -> Bool {
  if name.is_empty() || name.length() > 64 {
    return false
  }
  name.all(ch => ch is ('a'..<='z' | '0'..<='9' | '-'))
}

///|
/// Hand-written entries need not use registry slugs, but an id still names
/// exactly one discoverable library entry and never an internal control dir.
fn valid_skill_id(id : String) -> Bool {
  !id.is_empty() &&
  !(id is ("." | "..")) &&
  !(id
  is (StagingDirectory
  | BackupDirectory
  | TrashDirectory
  | DisabledDirectory
  | LockDirectory)) &&
  !id.contains("/") &&
  !id.contains("\\")
}

///|
/// A safe single-segment library name derived from a skill's `owner/name`
/// identity: lowercased, with every run of other characters collapsed to one
/// `-` and no leading or trailing `-`. `Yoorkin/cowsay` -> `yoorkin-cowsay`.
/// The registry's own (possibly slash-bearing) name can never become a path.
fn slugify(name : String) -> String {
  let builder = StringBuilder()
  let mut wrote_alnum = false
  let mut pending_dash = false
  for ch in name {
    let lowered = ch.to_ascii_lowercase()
    if lowered is ('a'..<='z' | '0'..<='9') {
      if pending_dash && wrote_alnum {
        builder.write_char('-')
      }
      builder.write_char(lowered)
      wrote_alnum = true
      pending_dash = false
    } else {
      pending_dash = true
    }
  }
  builder.to_string()[:64].to_owned()
}

///|
fn decode_sidecar(text : String) -> InstalledSource? {
  let json = @json.parse(text) catch { _ => return None }
  guard json
    is {
      "kind": String("standalone"),
      "module": String(module_name),
      "version": String(version),
      ..
    } else {
    return None
  }
  Some({
    label: skill_reference(module_name, version),
    registry: { module_name, },
  })
}

///|
async fn try_read_text(path : String) -> String? {
  Some(@fs.read_text(path)) catch {
    _ => None
  }
}

///|
async fn read_installed_source(target : String) -> InstalledSource? {
  let sidecar = @path.Path(target).join(Path(SidecarFile)).to_string()
  guard try_read_text(sidecar) is Some(text) else { return None }
  decode_sidecar(text)
}

///|
fn SkillLibrary::writable_user(
  self : SkillLibrary,
) -> WritableLibrary raise SkillsError {
  guard self.user is Some(user) else {
    raise SkillsError(
      "cannot locate the skills library; set OPENSEEK_GLOBAL_SKILLS_DIR",
    )
  }
  user
}

///|
/// Download one registry skill archive and install it into this library as
/// `<slug>/`. Existing entries installed by OpenSeek are upgraded in place,
/// preserving their enabled state; hand-written entries are never overwritten,
/// and built-in skills managed by OpenSeek cannot be installed or updated from
/// the marketplace. `on_committed` runs after the staged directory becomes
/// live, while the library lock and cancellation shield are still held.
pub async fn SkillLibrary::install(
  self : SkillLibrary,
  module_name~ : String,
  version~ : String,
  registry~ : String = DefaultRegistry,
  on_committed? : (InstalledSkill) -> Unit,
) -> InstalledSkill {
  let entry = skill_reference(module_name, version)
  let slug = slugify(module_name)
  guard valid_slug(slug) else {
    raise SkillsError("registry entry \{entry} has no installable name")
  }
  if self.builtin_dir is Some(builtin_root) &&
    builtin_matches_install(builtin_root, module_name~, slug~) {
    raise SkillsError(
      "built-in skills are managed by OpenSeek and cannot be updated from the marketplace",
    )
  }
  let user = self.writable_user()
  let (archive, digest) = fetch_archive(registry, entry)
  let skill = skill_files(archive, entry)
  let text = @utf8.decode(skill.skill_md) catch {
    _ =>
      raise SkillsError("the archive for \{entry} holds an unreadable SKILL.md")
  }
  let (name, description) = @agent_skill.parse_frontmatter(text, slug)
  let provenance : Json = {
    "kind": "standalone",
    "module": module_name,
    "version": version,
    "digest": digest,
  }
  user.with_lock(() => {
    if self.builtin_dir is Some(builtin_root) &&
      builtin_matches_install(builtin_root, module_name~, slug~) {
      raise SkillsError(
        "built-in skills are managed by OpenSeek and cannot be updated from the marketplace",
      )
    }
    user.recover_all()
    let location = user.locate(slug)
    let library = location.library
    let target = library.target(slug)
    let sidecar = @path.Path(target).join(Path(SidecarFile)).to_string()
    // Check ownership after acquiring the library lock:
    // another request may have installed this slug while the network fetch ran.
    let target_exists = path_exists_under(target, id=slug)
    let has_sidecar = if target_exists {
      path_exists_under(sidecar, id=slug)
    } else {
      false
    }
    guard !target_exists || has_sidecar else {
      raise SkillsError(
        "a skill named \{slug} already exists in your library; not overwriting it",
      )
    }
    library.stage(slug, skill.files, provenance.stringify())
    let installed : InstalledSkill = {
      id: slug,
      name,
      description,
      source: Some(entry),
      registry: Some({ module_name, }),
      enabled: location.enabled,
      builtin: false,
    }
    library.activate(installed, on_committed?)
    installed
  })
}

///|
/// The library's contents, mirroring the engine's discovery rules: every
/// `<name>/SKILL.md`. Built-in skills from `builtin_dir` always take precedence
/// over same-id entries in the user library. Enabled and disabled user entries
/// are both included. Entries with a standalone installation record include
/// their registry source.
pub async fn SkillLibrary::installed(
  self : SkillLibrary,
) -> Array[InstalledSkill] {
  let skills = match self.builtin_dir {
    Some(dir) => read_builtins(dir.to_string())
    None => []
  }
  let builtin_ids : Set[String] = Set([ for skill in skills => skill.id ])
  if self.user is Some(user) {
    let user_skills = user
      .with_existing_lock(() => {
        user.recover_all()
        let listed = user.list_entries(enabled=true)
        listed.append(user.disabled().list_entries(enabled=false))
        listed
      })
      .unwrap_or([])
    for skill in user_skills {
      if !builtin_ids.contains(skill.id) {
        skills.push(skill)
      }
    }
  }
  // Keep one stable order across built-in, enabled, and disabled entries.
  skills.sort_by((a, b) => a.name.compare(b.name))
  skills
}

///|
async fn WritableLibrary::list_entries(
  self : WritableLibrary,
  enabled~ : Bool,
) -> Array[InstalledSkill] {
  let entries = @fs.readdir(self.root.to_string()) catch { _ => return [] }
  let skills : Array[InstalledSkill] = []
  for entry in entries {
    guard try_read_text(self.skill_file(entry)) is Some(text) else { continue }
    let (name, description) = @agent_skill.parse_frontmatter(text, entry)
    let installed_source = read_installed_source(self.target(entry))
    skills.push({
      id: entry,
      name,
      description,
      source: installed_source.map(source => source.label),
      registry: installed_source.map(source => source.registry),
      enabled,
      builtin: false,
    })
  }
  skills
}

///|
/// Read an installed skill without exposing the library root to callers.
pub async fn SkillLibrary::read_content(
  self : SkillLibrary,
  id : String,
) -> String {
  guard valid_skill_id(id) else { raise SkillsError("invalid skill id: \{id}") }
  if self.builtin_dir is Some(builtin_root) &&
    builtin_has_skill(builtin_root, id) {
    return read_builtin_content(builtin_root, id)
  }
  guard self.user is Some(user) else {
    raise SkillsError("skill \{id} has no readable SKILL.md")
  }
  guard user.with_existing_lock(() => {
      user.recover_all()
      let location = user.locate(id)
      let path = location.library.skill_file(id)
      let content = @fs.read_text(path) catch {
        @os_error.OsError(NotFound | NotDirectory, ..) =>
          raise SkillsError("skill \{id} has no readable SKILL.md")
        error => raise SkillsError("cannot read SKILL.md for \{id}: \{error}")
      }
      guard @utf8.encode(content).length() <= MaxPreviewBytes else {
        raise SkillsError("SKILL.md is too large to preview")
      }
      content
    })
    is Some(content) else {
    raise SkillsError("skill \{id} has no readable SKILL.md")
  }
  content
}

///|
/// Remove one installed skill. Only entries carrying our provenance sidecar
/// are removable — a hand-written skill is the user's file, not ours to
/// delete, and built-in skills cannot be uninstalled. `on_committed` runs
/// after the live directory moves under `.trash`, before any best-effort
/// physical deletion.
pub async fn SkillLibrary::uninstall(
  self : SkillLibrary,
  id : String,
  on_committed? : () -> Unit,
) -> Unit {
  guard valid_slug(id) else { raise SkillsError("invalid skill id: \{id}") }
  if self.builtin_dir is Some(builtin_root) &&
    builtin_has_skill(builtin_root, id) {
    raise SkillsError("built-in skills cannot be uninstalled")
  }
  let user = self.writable_user()
  guard user.with_existing_lock(() => {
      if self.builtin_dir is Some(builtin_root) &&
        builtin_has_skill(builtin_root, id) {
        raise SkillsError("built-in skills cannot be uninstalled")
      }
      user.recover_all()
      let location = user.locate(id)
      let target = location.library.target(id)
      guard @fs.exists(target) else {
        raise SkillsError("no skill named \{id} in the library")
      }
      guard @fs.exists(@path.Path(target).join(Path(SidecarFile)).to_string()) else {
        raise SkillsError(
          "\{id} was not installed from the registry; remove it by hand",
        )
      }
      location.library.move_to_trash(id, on_committed?)
    })
    is Some(_) else {
    raise SkillsError("no skill named \{id} in the library")
  }
}

///|
/// Enable or disable an installed entry with a same-filesystem rename. The
/// complete directory (including supporting files and provenance) moves
/// together. Repeated requests are idempotent. Built-in skills are always
/// enabled and cannot be toggled.
pub async fn SkillLibrary::set_enabled(
  self : SkillLibrary,
  id : String,
  enabled~ : Bool,
  on_committed? : () -> Unit,
) -> Unit {
  guard valid_skill_id(id) else { raise SkillsError("invalid skill id: \{id}") }
  if self.builtin_dir is Some(builtin_root) &&
    builtin_has_skill(builtin_root, id) {
    raise SkillsError("built-in skills cannot be disabled")
  }
  let user = self.writable_user()
  guard user.with_existing_lock(() => {
      if self.builtin_dir is Some(builtin_root) &&
        builtin_has_skill(builtin_root, id) {
        raise SkillsError("built-in skills cannot be disabled")
      }
      user.recover_all()
      let location = user.locate(id)
      guard location.library.has_skill(id) else {
        raise SkillsError("no skill named \{id} in the library")
      }
      guard location.enabled != enabled else { return }
      let destination = {
        guard enabled else { user.disabled() }
        user
      }
      @fs.mkdir(
        destination.root.to_string(),
        recursive=true,
        allow_existing=true,
      )
      @async.protect_from_cancel(() => {
        @fs.rename(
          location.library.child(id),
          destination.child(id),
          replace=false,
        ) catch {
          error => raise SkillsError("cannot move skill \{id}: \{error}")
        }
        if on_committed is Some(callback) {
          callback()
        }
      })
    })
    is Some(_) else {
    raise SkillsError("no skill named \{id} in the library")
  }
}
