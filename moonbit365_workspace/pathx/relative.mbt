///|
/// A workspace-relative path. Only `/` separates components, including
/// on Windows. Use `Path::to_relative` to convert native path spellings.
#derive(Debug, Eq, Hash)
pub(all) struct Relative(String)

///|
/// Render the relative spelling at protocol boundaries.
pub impl Show for Relative with fn output(self, logger) {
  logger.write_string(self.0)
}

///|
/// The zero-segment relative path naming the workspace root itself.
pub fn Relative::root() -> Relative {
  Relative("")
}

///|
/// Whether this is the workspace root.
pub fn Relative::is_root(self : Relative) -> Bool {
  self.0.is_empty()
}

///|
/// Normalize dot segments and redundant separators with POSIX rules.
/// A backslash remains an ordinary path character.
pub fn Relative::normalize(self : Relative) -> Relative {
  let normalized = normalize_posix(self.0)
  if normalized == "." {
    Relative::root()
  } else {
    Relative(normalized)
  }
}

///|
/// Whether `path` is this relative path or one of its descendants, comparing
/// normalized POSIX components without distinguishing trailing slashes.
///
/// `Relative::root()` contains every relative path that stays within the
/// workspace, and does not contain rooted (`/`) or parent-escaping (`..`)
/// spellings.
pub fn Relative::contains(self : Relative, path : Relative) -> Bool {
  let root = parse_posix(self.0)
  let target = parse_posix(path.0)
  if root.absolute != target.absolute {
    return false
  }
  if root.parent_ups < target.parent_ups {
    return false
  }
  if root.parent_ups > target.parent_ups {
    return root.segments.is_empty()
  }
  if root.segments.length() > target.segments.length() {
    return false
  }
  for i in 0..<root.segments.length() {
    if root.segments[i] != target.segments[i] {
      return false
    }
  }
  true
}

///|
priv struct ParsedPosix {
  absolute : Bool
  parent_ups : Int32
  segments : Array[StringView]
}

///|
fn parse_posix(path : String) -> ParsedPosix {
  let absolute = path.has_prefix("/")
  let mut parent_ups = 0
  let segments : Array[StringView] = []
  for part in path.split("/") {
    match part {
      "" | "." => continue
      ".." =>
        if segments.length() > 0 {
          ignore(segments.pop())
        } else if !absolute {
          parent_ups += 1
        }
      _ => segments.push(part)
    }
  }
  { absolute, parent_ups, segments, }
}

///|
/// Preserve a final separator, including "./" when all segments cancel.
fn normalize_posix(path : String) -> String {
  let parsed = parse_posix(path)
  let suffix = if path.has_suffix("/") { "/" } else { "" }
  if parsed.parent_ups == 0 && parsed.segments.is_empty() {
    return if parsed.absolute { "/" } else { "." + suffix }
  }
  let out = StringBuilder()
  if parsed.absolute {
    out.write_char('/')
  }
  let mut first = true
  for _ in 0..<parsed.parent_ups {
    if !first {
      out.write_char('/')
    }
    out.write_string("..")
    first = false
  }
  for segment in parsed.segments {
    if !first {
      out.write_char('/')
    }
    out.write_view(segment)
    first = false
  }
  out.write_string(suffix)
  out.to_string()
}

///|
pub extend Relative with Show::{output, to_string}
