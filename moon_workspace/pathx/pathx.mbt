// Host path operations use core/path. Convert separators when crossing
// from a host spelling into a workspace-relative path.

///|
/// A path spelling that has not been classified as absolute or relative.
/// Every string is representable: validation belongs to conversions such as
/// `Path::to_absolute`, not to this transport type.
#derive(Debug, Eq)
pub(all) struct Path(String)

///|
/// Render the original path spelling at operating-system boundaries.
pub impl Show for Path with fn output(self, logger) {
  logger.write_string(self.0)
}

///|
/// Append a relative path and normalize the result using the current host's
/// path rules. The result remains unclassified because a relative `self` still
/// produces a relative path. Requiring `Relative` makes the caller classify
/// the child instead of silently appending an unclassified path.
pub fn Path::join(self : Path, child : Relative) -> Path {
  Path(@path.Path(self.0).join(Path(child.0)).to_string())
}

///|
/// Failure to obtain the current directory when a path depends on it.
pub using @path {type ResolveError}

///|
/// Resolve this spelling against the current working directory using the
/// current host's path rules. Raises if that directory is needed but unavailable.
pub fn Path::resolve(self : Path) -> Absolute raise ResolveError {
  Absolute(@path.Path(self.0).resolve().to_string())
}

///|
/// The current host's directory portion of this path.
pub fn Path::dirname(self : Path) -> Path {
  Path(@path.Path(self.0).dirname().to_string())
}

///|
/// The final component according to the current host's path rules.
pub fn Path::basename(self : Path) -> StringView {
  @path.Path(self.0).basename()
}

///|
/// The final component's extension according to the current host's path
/// rules.
pub fn Path::extname(self : Path) -> StringView {
  @path.Path(self.0).extname()
}

///|
/// Whether the spelling is absolute according to the current host.
pub fn Path::is_host_absolute(self : Path) -> Bool {
  @path.Path(self.0).is_absolute()
}

///|
/// The current-host relative path from `base` to this path. Raises if either
/// spelling needs the current directory and it is unavailable.
pub fn Path::relative(self : Path, base~ : Path) -> Path raise ResolveError {
  Path(@path.Path(self.0).relative(base=Path(base.0)).to_string())
}

///|
/// A filesystem path that is absolute on the current host. Other packages may
/// inspect and pattern-match the original spelling, but only this package can
/// construct one after validating a `Path`.
#derive(Debug, Eq, Hash)
pub struct Absolute(String)

///|
/// Render the validated absolute spelling at operating-system boundaries.
pub impl Show for Absolute with fn output(self, logger) {
  logger.write_string(self.0)
}

///|
/// Forget the absolute classification while retaining the spelling.
pub fn Absolute::to_path(self : Absolute) -> Path {
  Path(self.0)
}

///|
/// Encode this host-native absolute path as the slash-rooted path component
/// carried by frontend resource URIs. POSIX paths already have that form;
/// Windows drive paths gain the URI root slash and a lowercase drive letter
/// (`C:\\Work` -> `/c:/Work`), matching frontend URI serialization.
///
/// UNC and Windows root-relative paths return `None`: a frontend resource URI
/// uses its authority for the owning device, so it has no second authority in
/// which to preserve a UNC server name. Rejecting those spellings keeps this
/// boundary reversible instead of silently changing their destination.
pub fn Absolute::to_uri_path(self : Absolute) -> String? {
  // A double-rooted spelling may carry implementation-defined network
  // semantics even on POSIX. Resource URIs have no authority available for
  // that second identity, so never collapse it into an ordinary local path.
  if @path.sep != '\\' && self.0 is ['/', '/', ..] {
    return None
  }
  let normalized = @path.Path(self.0).normalize().to_string()
  if @path.sep == '\\' {
    let normalized = normalized.replace_all(old="\\", new="/")
    guard normalized is [drive, ':', '/', .. rest] &&
      drive.is_ascii_alphabetic() else {
      return None
    }
    Some("/\{drive.to_ascii_lowercase()}:/\{rest}")
  } else {
    Some(normalized)
  }
}

///|
/// Raised by `Absolute::resource_path` for a path with no reversible resource
/// URI spelling, such as a UNC path.
pub suberror UnsupportedResourcePath {
  UnsupportedResourcePath
}

///|
pub impl Show for UnsupportedResourcePath with fn output(_self, logger) {
  logger.write_string("UNC paths are not supported by frontend resources")
}

///|
/// `to_uri_path` for a path that must cross the frontend resource boundary.
pub fn Absolute::resource_path(
  self : Absolute,
) -> String raise UnsupportedResourcePath {
  guard self.to_uri_path() is Some(path) else { raise UnsupportedResourcePath }
  path
}

///|
/// Decode a frontend resource URI's slash-rooted path component into an
/// absolute path for this host. Windows accepts only the reversible drive
/// form produced by `Absolute::to_uri_path`; POSIX accepts its ordinary
/// slash-rooted absolute paths. UNC is deliberately outside the transport
/// contract because the URI authority belongs to the device channel.
/// Raises `InvalidResourcePath` for a spelling outside that contract.
pub fn Absolute::parse_resource_path(
  path : String,
) -> Absolute raise InvalidResourcePath {
  guard path is ['/', ..] && !(path is ['/', '/', ..]) else {
    raise InvalidResourcePath
  }
  let native = if @path.sep == '\\' {
    guard path is ['/', drive, ':', '/', ..] && drive.is_ascii_alphabetic() else {
      raise InvalidResourcePath
    }
    Path(path[1:].to_owned())
  } else {
    Path(path)
  }
  guard native.normalize().to_absolute() is Some(absolute) else {
    raise InvalidResourcePath
  }
  absolute
}

///|
/// A resource path that cannot name an absolute path on this host.
pub suberror InvalidResourcePath {
  InvalidResourcePath
}

///|
pub impl Show for InvalidResourcePath with fn output(_self, logger) {
  logger.write_string("path is not absolute")
}

///|
pub extend InvalidResourcePath with Show::{output, to_string}

///|
/// Append a relative path and normalize the absolute result using the current
/// host's path rules.
pub fn Absolute::join(self : Absolute, child : Relative) -> Absolute {
  Absolute(self.to_path().join(child).0)
}

///|
/// Convert a path when it is absolute according to the current host. A foreign
/// platform's absolute-path syntax is not accepted because the host filesystem
/// cannot interpret it as that absolute location.
pub fn Path::to_absolute(self : Path) -> Absolute? {
  if self.is_host_absolute() {
    Some(Absolute(self.0))
  } else {
    None
  }
}

///|
/// Classify a host spelling without resolving dot segments. Windows
/// separators become slashes. POSIX backslashes are filename characters.
pub fn Path::to_relative(self : Path) -> Relative? {
  if self.is_host_absolute() {
    None
  } else {
    Some(Relative(forward_slashes(self.0)))
  }
}

///|
/// Normalize dot segments and redundant separators using the current host's
/// path rules. The returned spelling uses the host's separator.
pub fn Path::normalize(self : Path) -> Path {
  Path(@path.Path(self.0).normalize().to_string())
}

///|
/// Return the workspace spelling as a path usable by the host.
pub fn Relative::to_path(self : Relative) -> Path {
  Path(self.0)
}

///|
/// Normalize the absolute path using the current host's rules, then render it
/// with forward slashes for serialization and comparison.
pub fn Absolute::normalize(self : Absolute) -> Absolute {
  Absolute(forward_slashes(self.to_path().normalize().0))
}

///|
/// Whether `path` is this absolute path or one of its descendants, comparing
/// after resolving dot segments and redundant separators with the host's path
/// rules, without distinguishing trailing slashes.
pub fn Absolute::contains(self : Absolute, path : Absolute) -> Bool {
  let root = trim_non_root_trailing_slash(self.normalize().0)
  let target = trim_non_root_trailing_slash(path.normalize().0)
  if target == root {
    return true
  }
  guard target.strip_prefix(root) is Some(rest) else { return false }
  root.has_suffix("/") || rest.has_prefix("/")
}

///|
fn trim_non_root_trailing_slash(path : String) -> StringView {
  if path == "/" {
    return path
  }
  if path is [drive, ':', '/'] && drive.is_ascii_alphabetic() {
    return path
  }
  if path is [.. rest, '/'] {
    rest
  } else {
    path
  }
}

///|
/// This path relative to the absolute directory `root`: `Some(Relative(""))`
/// when they are the same directory, `Some(Relative("a/b"))` for a
/// descendant, `None` for anything outside. Dot segments and redundant
/// separators are resolved using the host's path rules, including Windows'
/// case-insensitive drive and component comparison. A Windows drive-less
/// rooted spelling may still need the current directory; failure to get it
/// raises `ResolveError` rather than returning `None`.
pub fn Absolute::relative_to(
  self : Absolute,
  root~ : Absolute,
) -> Relative? raise ResolveError {
  // `@path.Path::relative` owns the platform comparison rules. In particular,
  // its Windows implementation folds path-component case before finding the
  // common prefix; comparing our slash-normalized strings here would reject a
  // real descendant whose drive or directory spelling used different case.
  guard self.to_path().relative(base=root.to_path()).to_relative()
    is Some(relative) else {
    // Windows returns the absolute target when roots/drives differ.
    return None
  }
  if relative.0 == ".." || relative.0.has_prefix("../") {
    None
  } else {
    Some(relative)
  }
}

///|
fn forward_slashes(path : String) -> String {
  if @path.sep == '\\' {
    path.replace_all(old="\\", new="/")
  } else {
    path
  }
}

///|
pub extend Absolute with Show::{output, to_string}

///|
pub extend Path with Show::{output, to_string}
