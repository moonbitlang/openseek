///|
/// Protected directory roots that general file-editing tools (`write`, `edit`,
/// `multi_edit`, `mbtx` script save) must never modify directly — for example,
/// a session's managed `artifacts/` directory, which accepts writes only
/// through the `artifact` tool.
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
/// either through its left-to-right kernel-resolved target (expanding existing
/// symlinks BEFORE applying `..`) or through its parent-canonicalized
/// requested location. Protected roots do not need to exist yet: both `path`
/// and each root resolve through existing path components so writes inside a
/// lazy directory (or through a symlinked alias, `link/../artifacts`, or
/// case-variant spelling on macOS/Windows) are blocked before the directory is
/// materialized.
pub async fn DeniedWriteRoots::deny_reason(
  self : DeniedWriteRoots,
  path : String,
) -> String? noraise {
  guard !self.roots.is_empty() else { return None }
  if path.contains_char('\u{0}') {
    return Some("path must not contain NUL bytes")
  }
  let windows = @async.platform is Windows
  let case_insensitive = @async.platform is (MacOS | Windows)
  let cwd = @fs.realpath(".") catch { _ => "." }
  let resolved = resolve_namei(cwd, path, windows~, follow_final=true)
  let requested_form = resolve_namei(cwd, path, windows~, follow_final=false)
  guard resolved is Some(resolved_path) && requested_form is Some(requested) else {
    // A dangling/unreadable symlink or unresolvable drive-relative path could
    // alias a protected root. Fail closed rather than letting the write run.
    return Some(
      "path does not resolve through a real directory (dangling or unreadable symlink)",
    )
  }
  for root in self.roots {
    let canon_root = resolve_namei(cwd, root, windows~, follow_final=true).unwrap_or_else(() => {
        absolutize_fallback(cwd, root, windows~)
      },
    )
    let fallback_root = absolutize_fallback(cwd, root, windows~)
    let fallback_path = absolutize_fallback(cwd, path, windows~)
    if path_is_under_root(
        canon_root,
        resolved_path,
        windows~,
        case_insensitive~,
      ) ||
      path_is_under_root(canon_root, requested, windows~, case_insensitive~) ||
      path_is_under_root(
        fallback_root,
        fallback_path,
        windows~,
        case_insensitive~,
      ) {
      return Some(self.reason)
    }
  }
  None
}

///|
/// Return `Some(reason)` when recursively creating `dir` (`mkdir -p`) could
/// enter or materialize any protected root in `self`, including intermediate
/// path prefixes before a trailing `..` (e.g. `artifacts/poison/../..`) or
/// paths containing NUL bytes that OS APIs would truncate.
pub async fn DeniedWriteRoots::deny_mkdir_reason(
  self : DeniedWriteRoots,
  dir : String,
) -> String? noraise {
  guard !self.roots.is_empty() else { return None }
  if self.deny_reason(dir) is Some(reason) {
    return Some(reason)
  }
  let windows = @async.platform is Windows
  let case_insensitive = @async.platform is (MacOS | Windows)
  let cwd = @fs.realpath(".") catch { _ => "." }
  guard split_anchor_and_segments(cwd, dir, windows~)
    is Some((anchor, segments)) else {
    return Some(
      "path does not resolve through a real directory (dangling or unreadable symlink)",
    )
  }
  let root_pairs : Array[(String, String)] = []
  for root in self.roots {
    let fallback_root = absolutize_fallback(cwd, root, windows~)
    let canon_root = resolve_namei(cwd, root, windows~, follow_final=true).unwrap_or(
      fallback_root,
    )
    root_pairs.push((canon_root, fallback_root))
  }
  fn matches_any_root(candidate : String) -> Bool {
    for pair in root_pairs {
      let (canon_root, fallback_root) = pair
      if path_is_under_root(canon_root, candidate, windows~, case_insensitive~) ||
        path_is_under_root(
          fallback_root,
          candidate,
          windows~,
          case_insensitive~,
        ) {
        return true
      }
    }
    false
  }

  let mut current = anchor
  let mut lexical = anchor
  for seg in segments {
    if seg == ".." {
      if path_exists_no_follow(current) {
        let real = @fs.realpath(current) catch {
          _ =>
            return Some(
              "path does not resolve through a real directory (dangling or unreadable symlink)",
            )
        }
        current = strip_root_slash(real, windows~)
      }
      current = parent_step(current, windows~)
      lexical = parent_step(lexical, windows~)
      if matches_any_root(current) || matches_any_root(lexical) {
        return Some(self.reason)
      }
      continue
    }
    let next = join_step(current, seg)
    lexical = join_step(lexical, seg)
    if path_exists_no_follow(next) {
      let real = @fs.realpath(next) catch {
        _ =>
          return Some(
            "path does not resolve through a real directory (dangling or unreadable symlink)",
          )
      }
      current = strip_root_slash(real, windows~)
    } else {
      current = next
    }
    if matches_any_root(current) || matches_any_root(lexical) {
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
fn is_ascii_alpha(unit : UInt16) -> Bool {
  (unit >= 'a' && unit <= 'z') || (unit >= 'A' && unit <= 'Z')
}

///|
fn is_windows_drive_prefix(path : String) -> Bool {
  path.length() >= 2 && is_ascii_alpha(path[0]) && path[1] == ':'
}

///|
fn is_windows_drive_absolute(path : String) -> Bool {
  is_windows_drive_prefix(path) &&
  path.length() >= 3 &&
  (path[2] == '/' || path[2] == '\\')
}

///|
fn is_windows_drive_relative(path : String) -> Bool {
  is_windows_drive_prefix(path) &&
  (path.length() == 2 || (path[2] != '/' && path[2] != '\\'))
}

///|
fn same_ascii_drive(a : String, b : String) -> Bool {
  guard is_windows_drive_prefix(a) && is_windows_drive_prefix(b) else {
    return false
  }
  let ca = if a[0] >= 'A' && a[0] <= 'Z' { a[0] + 32 } else { a[0] }
  let cb = if b[0] >= 'A' && b[0] <= 'Z' { b[0] + 32 } else { b[0] }
  ca == cb
}

///|
/// Unwrap Win32 extended-length (`\\?\`) and device (`\\.\`) prefixes that
/// normalize cleanly to standard drive or UNC paths (`C:/...`, `//srv/share/...`).
/// Returns `None` (fail closed) for raw Win32 device namespaces such as
/// `\\?\Volume{...}`, `\\?\GLOBALROOT\...`, `\\.\PhysicalDrive0`, or
/// drive-relative extended paths (`\\?\C:rel`) whose targets cannot be
/// compared reliably against protected roots.
fn normalize_windows_device_prefix(slash_path : String) -> String? {
  if slash_path == "//?" || slash_path == "//." {
    return None
  }
  if slash_path.has_prefix("//?/") || slash_path.has_prefix("//./") {
    let tail = slash_path.exact_view(start=4).to_owned()
    if tail.length() >= 4 && tail.exact_view(end=4).to_lower() == "unc/" {
      return Some("//" + tail.exact_view(start=4).to_owned())
    }
    if is_windows_drive_absolute(tail) {
      return Some(tail)
    }
    return None
  }
  Some(slash_path)
}

///|
fn strip_root_slash(path : String, windows~ : Bool) -> String {
  let normalized = if windows {
    let slash = path.replace_all(old="\\", new="/")
    normalize_windows_device_prefix(slash).unwrap_or(slash)
  } else {
    path
  }
  if normalized == "/" {
    return "/"
  }
  if windows &&
    normalized.length() == 3 &&
    is_windows_drive_prefix(normalized) &&
    normalized[2] == '/' {
    return normalized
  }
  let mut end = normalized.length()
  while end > 1 && normalized[end - 1] == '/' {
    if windows && end == 3 && is_windows_drive_prefix(normalized) {
      break
    }
    end -= 1
  }
  normalized.exact_view(end~).to_owned()
}

///|
fn split_anchor_and_segments(
  cwd : String,
  raw : String,
  windows~ : Bool,
) -> (String, Array[String])? {
  if raw.contains_char('\u{0}') || cwd.contains_char('\u{0}') {
    return None
  }
  let clean_cwd = strip_root_slash(cwd, windows~)
  let path = if windows {
    guard normalize_windows_device_prefix(raw.replace_all(old="\\", new="/"))
      is Some(unwrapped) else {
      return None
    }
    unwrapped
  } else {
    raw
  }
  let (anchor, rest) : (String, String) = if windows {
    if path.has_prefix("//") {
      // UNC path: //server/share/rest
      let body = path.exact_view(start=2).to_owned()
      let parts = body.split("/").map(p => p.to_owned()).collect()
      guard parts.length() >= 2 &&
        !parts[0].is_empty() &&
        !parts[1].is_empty() &&
        !parts[0].contains_char(':') &&
        !parts[1].contains_char(':') else {
        return None
      }
      let unc_root = "//\{parts[0]}/\{parts[1]}"
      let tail = if parts.length() > 2 { parts[2:].join("/") } else { "" }
      (unc_root, tail)
    } else if is_windows_drive_absolute(path) {
      (path.exact_view(end=3).to_owned(), path.exact_view(start=3).to_owned())
    } else if is_windows_drive_relative(path) {
      guard same_ascii_drive(path, clean_cwd) else { return None }
      (clean_cwd, path.exact_view(start=2).to_owned())
    } else if path.has_prefix("/") {
      guard is_windows_drive_prefix(clean_cwd) else { return None }
      (
        clean_cwd.exact_view(end=2).to_owned() + "/",
        path.exact_view(start=1).to_owned(),
      )
    } else {
      (clean_cwd, path)
    }
  } else if path.has_prefix("/") {
    ("/", path.exact_view(start=1).to_owned())
  } else {
    (clean_cwd, path)
  }
  let segments : Array[String] = []
  for part in rest.split("/") {
    let seg = part.to_owned()
    if seg.is_empty() || seg == "." {
      continue
    }
    // Reject colons in non-drive Windows segments (blocks NTFS ADS such as
    // `artifacts::$INDEX_ALLOCATION` and `:stream` aliases).
    if windows && seg.contains_char(':') {
      return None
    }
    segments.push(seg)
  }
  Some((anchor, segments))
}

///|
fn join_step(base : String, seg : String) -> String {
  if base == "/" || base.has_suffix("/") {
    "\{base}\{seg}"
  } else {
    "\{base}/\{seg}"
  }
}

///|
fn parent_step(path : String, windows~ : Bool) -> String {
  let clean = strip_root_slash(path, windows~)
  if clean == "/" {
    return "/"
  }
  if windows && clean.length() == 3 && is_windows_drive_prefix(clean) {
    return clean
  }
  if windows && clean.has_prefix("//") {
    let body = clean.exact_view(start=2).to_owned()
    let parts = body.split("/").map(p => p.to_owned()).collect()
    if parts.length() <= 2 {
      return clean
    }
  }
  match clean.rev_split_once("/") {
    Some((parent, _)) =>
      if parent.is_empty() {
        "/"
      } else if windows &&
        parent.length() == 2 &&
        is_windows_drive_prefix(parent.to_owned()) {
        parent.to_owned() + "/"
      } else {
        parent.to_owned()
      }
    None => clean
  }
}

///|
/// Resolve `raw` left-to-right following kernel `namei` semantics: before
/// traversing `..` or descending through an existing entry, resolve the
/// accumulated prefix with `@fs.realpath` so symlinks expand BEFORE `..` pops
/// a parent directory. Returns `None` on dangling/unreadable symlinks or
/// unresolvable cross-drive relative paths (fail-closed).
async fn resolve_namei(
  cwd : String,
  raw : String,
  windows~ : Bool,
  follow_final~ : Bool,
) -> String? noraise {
  guard split_anchor_and_segments(cwd, raw, windows~)
    is Some((anchor, segments)) else {
    return None
  }
  let mut current = anchor
  let last_index = segments.length() - 1
  for index, seg in segments {
    if seg == ".." {
      if path_exists_no_follow(current) {
        let real = @fs.realpath(current) catch { _ => return None }
        current = strip_root_slash(real, windows~)
      }
      current = parent_step(current, windows~)
      continue
    }
    let next = join_step(current, seg)
    let should_follow = follow_final || index < last_index
    if should_follow && path_exists_no_follow(next) {
      let real = @fs.realpath(next) catch { _ => return None }
      current = strip_root_slash(real, windows~)
    } else {
      current = next
    }
  }
  if follow_final && path_exists_no_follow(current) {
    let real = @fs.realpath(current) catch { _ => return None }
    current = strip_root_slash(real, windows~)
  }
  Some(current)
}

///|
fn absolutize_fallback(cwd : String, path : String, windows~ : Bool) -> String {
  let clean = if windows { strip_root_slash(path, windows=true) } else { path }
  let joined = if @path.Path(clean).is_absolute() ||
    (windows && (clean.has_prefix("//") || is_windows_drive_absolute(clean))) {
    clean
  } else {
    join_step(strip_root_slash(cwd, windows~), clean)
  }
  strip_root_slash(@path.Path(joined).normalize().to_string(), windows~)
}

///|
fn canonical_compare_key(
  path : String,
  windows~ : Bool,
  case_insensitive~ : Bool,
) -> String {
  let clean = strip_root_slash(path, windows~)
  let adjusted = if windows {
    let parts = clean.split("/").map(p => p.to_owned()).collect()
    let normalized_parts : Array[String] = []
    for index, seg in parts {
      if index == 0 && is_windows_drive_prefix(seg) {
        normalized_parts.push(seg)
      } else if seg.is_empty() {
        normalized_parts.push(seg)
      } else {
        // Win32 strips trailing dots and spaces from each path component.
        let mut end = seg.length()
        while end > 0 && (seg[end - 1] == '.' || seg[end - 1] == ' ') {
          end -= 1
        }
        normalized_parts.push(seg.exact_view(end~).to_owned())
      }
    }
    normalized_parts.join("/")
  } else {
    clean
  }
  let stripped = strip_root_slash(adjusted, windows~)
  if case_insensitive {
    stripped.to_lower()
  } else {
    stripped
  }
}

///|
fn path_is_under_root(
  root : String,
  candidate : String,
  windows~ : Bool,
  case_insensitive~ : Bool,
) -> Bool {
  let norm_root = canonical_compare_key(root, windows~, case_insensitive~)
  let norm_candidate = canonical_compare_key(
    candidate,
    windows~,
    case_insensitive~,
  )
  if norm_root == "/" {
    return norm_candidate.has_prefix("/")
  }
  if windows && norm_root.length() == 3 && is_windows_drive_prefix(norm_root) {
    return norm_candidate.has_prefix(norm_root)
  }
  norm_candidate == norm_root || norm_candidate.has_prefix("\{norm_root}/")
}
