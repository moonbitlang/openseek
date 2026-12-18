///|
/// Protected directory roots that general file-editing tools (`write`, `edit`,
/// `multi_edit`) must never modify directly — for example, a session's managed
/// `artifacts/` directory, which accepts writes only through the `artifact` tool.
struct DeniedWriteRoots {
  roots : Array[String]
  reason : String
}

///|
/// Build a protected-directory guard with the denial message returned when a
/// general write or edit targets any path under `roots`.
pub fn DeniedWriteRoots::DeniedWriteRoots(
  roots : Array[String],
  reason~ : String,
) -> DeniedWriteRoots {
  { roots: roots.copy(), reason, }
}

///|
/// Return `Some(reason)` when `path` targets any protected root in `self`,
/// either through its canonical symlink-resolved target or through its
/// parent-canonicalized requested location. Protected roots do not need to
/// exist yet: both `path` and each root resolve through their deepest existing
/// ancestor so writes inside a lazy directory (or through a symlinked alias)
/// are blocked before the directory is materialized.
pub async fn DeniedWriteRoots::deny_reason(
  self : DeniedWriteRoots,
  path : String,
) -> String? noraise {
  guard !self.roots.is_empty() else { return None }
  let cwd = @fs.realpath(".") catch { _ => "." }
  let abs_path = absolutize_against(cwd, path)
  let resolved = resolve_existing_prefix(abs_path)
  let requested_form = match @workspace_path.parent_dir(abs_path) {
    Some(parent) =>
      match resolve_existing_prefix(parent) {
        Some(real_parent) =>
          Some(
            @workspace_path.join_child(
              real_parent,
              @workspace_path.path_basename(abs_path),
            ),
          )
        None => None
      }
    None => resolved
  }
  guard resolved is Some(resolved_path) && requested_form is Some(requested) else {
    // A dangling or unreadable symlink on the path could alias a not-yet-
    // created protected root. Fail closed rather than letting the write run.
    return Some(
      "path does not resolve through a real directory (dangling or unreadable symlink)",
    )
  }
  for root in self.roots {
    let abs_root = absolutize_against(cwd, root)
    let canon_root = resolve_existing_prefix(abs_root).unwrap_or(abs_root)
    if @workspace_path.is_under_workspace_root(canon_root, resolved_path) ||
      @workspace_path.is_under_workspace_root(canon_root, requested) ||
      @workspace_path.is_under_workspace_root(abs_root, abs_path) {
      return Some(self.reason)
    }
  }
  None
}

///|
/// Evaluate both an optional allowlist `WriteScope` and an optional
/// `DeniedWriteRoots` guard against `path`.
pub async fn deny_write(
  write_scope? : WriteScope,
  denied_writes? : DeniedWriteRoots,
  path : String,
) -> String? noraise {
  if write_scope is Some(scope) && scope.deny_reason(path) is Some(reason) {
    return Some(reason)
  }
  if denied_writes is Some(denied) && denied.deny_reason(path) is Some(reason) {
    return Some(reason)
  }
  None
}

///|
fn absolutize_against(cwd : String, path : String) -> String {
  let joined = if @path.Path(path).is_absolute() {
    path
  } else {
    "\{cwd}/\{path}"
  }
  @path.Path(joined).normalize().to_string()
}
