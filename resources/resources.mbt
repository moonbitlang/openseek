///|
const ResourcesDirEnv : String = "OPENSEEK_RESOURCES_DIR"

///|
/// Bundled resource lookup policy.
/// - `Default`: `OPENSEEK_RESOURCES_DIR` → `~/.openseek/share`.
/// - `Disabled`: treat bundled resources as absent without inspecting env or home.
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
///
/// A missing directory means this installation has no bundled resources.
/// Other filesystem failures and an invalid layout propagate so callers do not
/// misreport inaccessible resources as absent.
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
  guard default_home_dir() is Some(home) && @path.Path(home).is_absolute() else {
    return None
  }
  let user_share = @path.Path(home)
    .join(Path(".openseek/share"))
    .normalize()
    .to_string()
  resolve_existing_directory(user_share)
}

///|
fn env_key_matches(name : String, target : String) -> Bool {
  if @async.platform is Windows {
    name.to_upper() == target.to_upper()
  } else {
    name == target
  }
}

///|
fn set_resources_env(env : Map[String, String], value : String) -> Unit {
  let duplicates = [
    for name in env.keys() if env_key_matches(name, ResourcesDirEnv) => name
  ]
  for name in duplicates {
    env.remove(name)
  }
  env[ResourcesDirEnv] = value
}

///|
fn normalize_resources_path(raw : String) -> String {
  let trimmed = raw.trim().to_owned()
  if trimmed.is_empty() {
    return ""
  }
  (@path.Path(trimmed).resolve() catch { _ => @path.Path(trimmed).normalize() }).to_string()
}

///|
/// Apply this resource lookup policy to a child process environment block so a
/// child spawned in another working directory resolves the same resource tree:
/// - `Disabled`: sets `OPENSEEK_RESOURCES_DIR=""`.
/// - `Bundled(path)`: sets `OPENSEEK_RESOURCES_DIR` to the resolved absolute path.
/// - `Default`: normalizes any existing non-empty relative `OPENSEEK_RESOURCES_DIR`
///   to an absolute path while preserving blank (disabled) and unset values.
pub fn Resources::apply_to_env(
  self : Resources,
  env : Map[String, String],
) -> Unit {
  match self {
    Disabled => set_resources_env(env, "")
    Bundled(dir) => set_resources_env(env, normalize_resources_path(dir))
    Default =>
      for name, raw in env {
        if env_key_matches(name, ResourcesDirEnv) {
          set_resources_env(env, normalize_resources_path(raw))
          break
        }
      }
  }
}

///|
/// Locate the bundled skills directory (`<resources>/skills`) for `self`.
///
/// A missing resources root or missing `skills` subdirectory returns `None`.
/// A non-directory `skills` entry or other filesystem failure propagates.
pub async fn Resources::skills_dir(self : Resources) -> String? {
  guard self.directory() is Some(root) else { return None }
  let skills = @path.Path(root).join(Path("skills")).normalize().to_string()
  resolve_existing_directory(skills)
}

///|
/// List non-hidden, non-`_build`, non-top-level-`skills` subdirectories under
/// `self` as relative forward-slash paths in lexical pre-order. Returns an
/// empty array when bundled resources are disabled or absent.
pub async fn Resources::list(self : Resources) -> Array[String] {
  guard self.directory() is Some(root) else { return [] }
  let result : Array[String] = []
  async fn visit(directory : String, prefix : String) -> Unit {
    let children : Array[String] = []
    for name in @fs.readdir(directory) {
      if !name.has_prefix(".") &&
        name != "_build" &&
        !(prefix.is_empty() && name == "skills") &&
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
