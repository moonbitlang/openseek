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
/// Whether `path` is this relative path or one of its descendants.
pub fn Relative::contains(self : Relative, path : Relative) -> Bool {
  contains_normalized(self.normalize().0, path.normalize().0)
}

///|
/// Preserve a final separator, including "./" when all segments cancel.
fn normalize_posix(path : String) -> String {
  let absolute = path.has_prefix("/")
  let parts : Array[StringView] = []
  for part in path.split("/") {
    match part {
      "" | "." => continue
      ".." =>
        if parts.length() > 0 && parts[parts.length() - 1] != ".." {
          ignore(parts.pop())
        } else if !absolute {
          parts.push(part)
        }
      _ => parts.push(part)
    }
  }
  let suffix = if path.has_suffix("/") { "/" } else { "" }
  if parts.is_empty() {
    return if absolute { "/" } else { "." + suffix }
  }
  let prefix = if absolute { "/" } else { "" }
  prefix + parts.join("/") + suffix
}

///|
/// Compare normalized spellings with forward-slash separators.
fn contains_normalized(root : String, path : String) -> Bool {
  if path == root {
    return true
  }
  let prefix = if root.has_suffix("/") { root } else { "\{root}/" }
  path.has_prefix(prefix)
}

///|
pub extend Relative with Show::{output, to_string}
