///|
const ResourcesDirEnv : String = "OPENSEEK_RESOURCES_DIR"

///|
/// Bundled resource lookup policy.
/// - `Default`: `OPENSEEK_RESOURCES_DIR` → `~/.openseek/share` → `../share`.
/// - `Disabled`: treat bundled resources as absent without inspecting env, home, or exe.
/// - `Bundled(path)`: resolve bundled resources from `path` directly.
pub(all) enum Resources {
  Default
  Disabled
  Bundled(String)
}

///|
/// Default bundled resource lookup policy.
pub let default : Resources = Default

///|
async fn resolve_existing_directory(directory : String) -> String? {
  let kind = @fs.kind(directory) catch {
    @os_error.OsError(NotFound, ..) => return None
    error => raise error
  }
  guard kind is Directory else {
    fail("bundled resources path is not a directory: \{directory}")
  }
  let resolved = @fs.realpath(directory) catch {
    @os_error.OsError(NotFound, ..) => return None
    error => raise error
  }
  Some(resolved)
}

///|
fn default_home_dir() -> String? {
  if @async.platform is Windows {
    if @env.get_env_var("USERPROFILE") is Some(raw) {
      let dir = raw.trim().to_owned()
      if !dir.is_empty() {
        return Some(dir)
      }
    }
  }
  if @env.get_env_var("HOME") is Some(raw) {
    let dir = raw.trim().to_owned()
    if !dir.is_empty() {
      return Some(dir)
    }
  }
  None
}

///|
/// Locate the bundled resources directory for `self`.
///
/// For `Default`, precedence is:
/// 1. `OPENSEEK_RESOURCES_DIR` (empty/blank disables bundled resources;
///    non-empty selects that directory directly).
/// 2. `~/.openseek/share` (`USERPROFILE` on Windows, `HOME` elsewhere) when the
///    home path is absolute and the directory exists.
/// 3. `../share` relative to this program's real executable directory,
///    following launcher symlinks.
///
/// A missing directory means this installation has no bundled resources.
/// Other filesystem failures, an invalid layout, and executable lookup errors
/// propagate so callers do not misreport inaccessible resources as absent.
pub async fn Resources::directory(self : Resources) -> String? {
  match self {
    Disabled => return None
    Bundled(path) => return resolve_existing_directory(path)
    Default => ()
  }
  if @env.get_env_var(ResourcesDirEnv) is Some(raw) {
    let dir = raw.trim().to_owned()
    if dir.is_empty() {
      return None
    }
    return resolve_existing_directory(dir)
  }
  if default_home_dir() is Some(home) && @path.Path(home).is_absolute() {
    let user_share = @path.Path(home)
      .join(Path(".openseek/share"))
      .normalize()
      .to_string()
    if resolve_existing_directory(user_share) is Some(dir) {
      return Some(dir)
    }
  }
  // Some platforms preserve the launcher's symlink spelling. Resolve the
  // executable itself before taking its parent, so links in PATH do not
  // redirect resource lookup to an unrelated installation.
  let directory = @path.Path(@fs.realpath(@exe.current_exe()))
    .dirname()
    .join(Path("../share"))
    .normalize()
    .to_string()
  resolve_existing_directory(directory)
}

///|
/// List non-hidden, non-`_build` subdirectories under `self` as relative
/// forward-slash paths in lexical pre-order. Returns an empty array when
/// bundled resources are disabled or absent.
pub async fn Resources::list(self : Resources) -> Array[String] {
  guard self.directory() is Some(root) else { return [] }
  let result : Array[String] = []
  async fn visit(directory : String, prefix : String) -> Unit {
    let children : Array[String] = []
    for name in @fs.readdir(directory) {
      if !name.has_prefix(".") &&
        name != "_build" &&
        @fs.kind("\{directory}/\{name}", follow_symlink=false) is Directory {
        children.push(name)
      }
    }
    children.sort_by(String::lexical_compare)
    for name in children {
      let relative = if prefix.is_empty() { name } else { "\{prefix}/\{name}" }
      result.push(relative)
      visit("\{directory}/\{name}", relative)
    }
  }
  visit(root, "")
  result
}
