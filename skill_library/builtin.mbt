// Read-only bundled built-in skills: pure directory scanning without creating
// locks, control directories, or performing recovery. Built-in slugs are
// reserved: when a bundled directory provides `<id>/SKILL.md`, it always takes
// precedence over any same-named entry in the user's writable library.

///|
/// List every readable `<id>/SKILL.md` under `builtin_dir` without creating
/// `.lock/` or mutating the directory. Missing or unreadable directories return
/// an empty array. Entries are sorted by display name to match `installed()`.
async fn read_builtins(builtin_dir : String) -> Array[InstalledSkill] {
  let root = @path.Path(builtin_dir)
  let entries = @fs.readdir(builtin_dir) catch { _ => return [] }
  let skills : Array[InstalledSkill] = []
  for entry in entries {
    guard valid_skill_id(entry) else { continue }
    let skill_path = root.join(Path(entry)).join(Path(SkillFile)).to_string()
    guard try_read_text(skill_path) is Some(text) else { continue }
    let (name, description) = @agent_skill.parse_frontmatter(text, entry)
    let installed_source = read_installed_source(
      root.join(Path(entry)).to_string(),
    )
    skills.push({
      id: entry,
      name,
      description,
      source: installed_source.map(source => source.label),
      registry: installed_source.map(source => source.registry),
      enabled: true,
      builtin: true,
    })
  }
  skills.sort_by((a, b) => a.name.compare(b.name))
  skills
}

///|
fn builtin_skill_file(builtin_dir : @path.Path, id : String) -> String {
  builtin_dir.join(Path(id)).join(Path(SkillFile)).to_string()
}

///|
async fn builtin_has_skill(builtin_dir : @path.Path, id : String) -> Bool {
  guard valid_skill_id(id) else { return false }
  try_read_text(builtin_skill_file(builtin_dir, id)) is Some(_)
}

///|
async fn builtin_matches_install(
  builtin_dir : @path.Path,
  module_name~ : String,
  slug~ : String,
) -> Bool {
  if builtin_has_skill(builtin_dir, slug) {
    return true
  }
  for skill in read_builtins(builtin_dir.to_string()) {
    if skill.registry is Some(identity) && identity.module_name == module_name {
      return true
    }
  }
  false
}

///|
async fn read_builtin_content(builtin_dir : @path.Path, id : String) -> String {
  let path = builtin_skill_file(builtin_dir, id)
  let content = @fs.read_text(path) catch {
    @os_error.OsError(NotFound | NotDirectory, ..) =>
      raise SkillsError("skill \{id} has no readable SKILL.md")
    error => raise SkillsError("cannot read SKILL.md for \{id}: \{error}")
  }
  guard @utf8.encode(content).length() <= MaxPreviewBytes else {
    raise SkillsError("SKILL.md is too large to preview")
  }
  content
}
