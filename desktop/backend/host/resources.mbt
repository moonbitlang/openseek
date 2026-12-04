///|
/// Tool and asset paths chosen by the embedding host. None means unavailable; shared
/// operations never reinterpret an absent bundled tool as a PATH fallback.
pub struct HostResources {
  moonbit : @moonbit.ToolchainSource
  viz : VizAssets?
  skills : @pathx.Path?
  builtin_skills : @pathx.Path?
}

///|
/// Explicit environment-based policy for unbundled tools and focused tests.
pub fn HostResources::from_path(builtin_skills? : @pathx.Path) -> HostResources {
  { moonbit: External, viz: None, skills: None, builtin_skills, }
}

///|
/// Locate the packaged `builtin-skills` directory beside an installed CLI
/// distribution binary (`<root>/bin/<exe>` -> `<root>/builtin-skills`).
/// Returns `None` for unbundled binaries without that sibling directory.
pub async fn bundled_builtin_skills(executable : String) -> @pathx.Path? {
  let resolved = @fs.realpath(executable) catch {
    @os_error.OsError(NotFound | NotDirectory, ..) => executable
    error => raise error
  }
  let candidate = @pathx.Path(resolved)
    .dirname()
    .dirname()
    .join("builtin-skills")
    .normalize()
  let exists = (@fs.kind(candidate.to_string()) is Directory) catch {
    @os_error.OsError(NotFound | NotDirectory, ..) => false
    error => raise error
  }
  if exists {
    Some(candidate)
  } else {
    None
  }
}

///|
/// The visualizer shell and compiled bundle used for a standalone export.
pub struct VizAssets {
  shell : String
  bundle : String
}
