///|
pub async fn exists(path : @pathx.Path) -> Bool {
  @fs.exists(path.to_string())
}

///|
/// Only a missing file is absent. Callers decide how to handle read errors.
pub async fn read_text_if_exists(path : @pathx.Path) -> String? {
  Some(@fs.read_text(path.to_string())) catch {
    @os_error.OsError(NotFound, ..) => None
    error => raise error
  }
}

///|
pub async fn write_text(path : @pathx.Path, content : String) -> Unit {
  @fs.write_text(path.to_string(), content, create_mode=CreateOrTruncate)
}

///|
/// Whether `path` names a directory. Only a path that is not there reads as
/// `false`: ENOENT, or ENOTDIR from a file-shaped ancestor. Every other
/// failure — permission, I/O, a symlink loop, an over-long name — raises, so
/// a caller cannot mistake "could not look" for "nothing there" and act on
/// an absence nobody observed.
pub async fn is_dir(path : @pathx.Path) -> Bool {
  try @fs.kind(path.to_string()) catch {
    @os_error.OsError(NotFound | NotDirectory, ..) => false
    error => raise error
  } noraise {
    kind => kind is Directory
  }
}

///|
/// A host owns its metadata, never the workspace containing it. For paths
/// inside a workspace, create one child at a time so even a concurrent
/// rename cannot cause mkdir to recreate the workspace. External stores
/// (including host state outside a checkout) keep recursive creation.
pub async fn ensure_dir(
  path : @pathx.Path,
  workspace? : @pathx.Absolute,
) -> Unit {
  if workspace is Some(root) &&
    path.to_absolute() is Some(dir) &&
    dir.relative_to(root~) is Some(relative) {
    if relative.is_root() {
      guard is_dir(path) else { fail("\{path} is not a directory") }
      return
    }
    let mut parent = root
    for part in relative.0.split("/") {
      parent = parent.join(part.to_owned())
      @fs.mkdir(parent.0, allow_existing=true)
    }
    return
  }
  @fs.mkdir(path.to_string(), recursive=true) catch {
    @os_error.OsError(AlreadyExists, ..) => ()
    error => raise error
  }
}
