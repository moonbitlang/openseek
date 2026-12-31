// The path variable: its separator, and the two ways this app prepends a
// directory to it. Shared by the engine's child environments and the bundled
// MoonBit toolchain's, which spawn children the same way and must agree on
// the platform separator and on the Windows `Path`-vs-`PATH` rule.

///|
/// The platform's path-variable separator: `;` on Windows, `:` elsewhere.
///
/// A `pub let`, not a `pub const`. A public `#cfg` const bakes whichever value
/// survived into `pkg.generated.mbti`, so regenerating the interface on Windows
/// rewrites it and the committed one no longer matches. A `let` records only
/// `path_sep : String`, which is identical on every platform.
/// `ExecutableSuffix` in `moonbit` has the same `#cfg` shape but is
/// private, so it never reaches an interface at all.
///
/// TODO(upstream): support `declare pub let`, so this note can sit on one
/// declaration instead of above the arms.
// declare pub let path_sep : String

///|
/// `;` on Windows — see the note above.
#cfg(platform="windows")
pub let path_sep : String = ";"

///|
/// `:` on non-Windows targets — see the note above.
#cfg(not(platform="windows"))
pub let path_sep : String = ":"

///|
/// `bin_dir` prepended to `current_path`, or `bin_dir` alone when there is no
/// path to extend.
pub fn prepend_to_path_env(bin_dir : String, current_path : String?) -> String {
  if current_path is Some(path) && !path.is_empty() {
    "\{bin_dir}\{path_sep}\{path}"
  } else {
    bin_dir
  }
}

///|
#cfg(platform="windows")
fn path_entry_matches(entry : StringView, target : String) -> Bool {
  entry.to_owned().equal_ignore_ascii_case(target)
}

///|
#cfg(not(platform="windows"))
fn path_entry_matches(entry : StringView, target : String) -> Bool {
  entry.to_owned() == target
}

///|
/// `bin_dir` appended to `current_path` when not already present, or `bin_dir`
/// alone when there is no path to extend. Used for fallback tools that must
/// yield to any user-installed binary already on `PATH`.
pub fn append_to_path_env(bin_dir : String, current_path : String?) -> String {
  guard current_path is Some(path) && !path.is_empty() else { return bin_dir }
  for entry in path.split(path_sep) {
    if path_entry_matches(entry, bin_dir) {
      return path
    }
  }
  "\{path}\{path_sep}\{bin_dir}"
}

///|
fn normalize_path_key(env : Map[String, String]) -> String {
  let spellings = [
    for name in env.keys() if name.equal_ignore_ascii_case("PATH") => name
  ]
  for index, name in spellings {
    if index > 0 {
      env.remove(name)
    }
  }
  spellings.get(0).unwrap_or("PATH")
}

///|
/// Prepend `bin_dir` to the environment block's path variable, in place, and
/// return the updated value. Windows blocks commonly spell the key `Path`
/// (and `@sys.get_env_vars` preserves that spelling); a block passed to a
/// child with `inherit_env=false` that carried a separate uppercase `PATH`
/// beside it would leave two path variables and make which one the child
/// observes a runtime coin toss. Update the spelling that already exists and
/// drop any duplicates.
pub fn prepend_path_entry(
  env : Map[String, String],
  bin_dir : String,
) -> String {
  let key = normalize_path_key(env)
  let joined = prepend_to_path_env(bin_dir, env.get(key))
  env[key] = joined
  joined
}

///|
/// Append `bin_dir` to the environment block's path variable, in place,
/// without duplicating an existing entry, and return the updated value.
/// Preserves the single-key `Path`-vs-`PATH` invariant on Windows.
pub fn append_path_entry(env : Map[String, String], bin_dir : String) -> String {
  let key = normalize_path_key(env)
  let joined = append_to_path_env(bin_dir, env.get(key))
  env[key] = joined
  joined
}

///|
/// Append `bin_dir` to this process's path variable as a fallback when not
/// already present, preserving the existing `Path`/`PATH` key spelling on
/// Windows. Returns whether the process environment was updated.
pub fn append_process_path_entry(bin_dir : String) -> Bool {
  let env = @sys.get_env_vars()
  let mut key = "PATH"
  let mut current : String? = None
  for name, value in env {
    if name.equal_ignore_ascii_case("PATH") {
      key = name
      current = Some(value)
      break
    }
  }
  let updated = append_to_path_env(bin_dir, current)
  if current == Some(updated) {
    return false
  }
  @sys.set_env_var(key, updated)
  true
}
