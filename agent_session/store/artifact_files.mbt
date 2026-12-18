///|
/// Prospective durable output directory beside the session transcript
/// (`<session-dir>/artifacts`), independent of ephemeral `scratch/`.
/// Writers create the directory on first publish.
pub async fn SessionStore::artifacts_dir(
  self : SessionStore,
  id : @agent_session.SessionId,
) -> String {
  @workspace_path.resolve(
    @fs.realpath("."),
    "\{self.session_dir(id)}/artifacts",
  )
}

///|
/// Legacy prospective output path inside the session's scratch directory
/// (`<session-dir>/scratch/artifact`). Retained for reading and forking
/// conversations created before dedicated session `artifacts/` directories.
pub async fn SessionStore::artifact_dir(
  self : SessionStore,
  id : @agent_session.SessionId,
) -> String {
  "\{self.scratch_dir(id)}/artifact"
}

///|
async fn validate_artifact_directory(
  parent : String,
  directory : String,
) -> Unit {
  guard @fs.kind(parent, follow_symlink=false) is Directory &&
    @fs.kind(directory, follow_symlink=false) is Directory else {
    fail("artifact directory must be a regular directory inside its session")
  }
}

///|
/// Copy flat durable artifacts from `source` to `destination`, skipping hidden
/// staging files (`.` prefix) and refusing subdirectories, symlinks, or
/// special files.
async fn copy_flat_artifacts(source : String, destination : String) -> Unit {
  let names : Array[String] = []
  for name in @fs.readdir(source, include_hidden=true) {
    if name.has_prefix(".") {
      continue
    }
    let from = "\{source}/\{name}"
    match @fs.kind(from, follow_symlink=false) {
      Regular => names.push(name)
      _ =>
        fail(
          "cannot fork session artifacts containing a subdirectory, symlink, or special file",
        )
    }
  }
  guard !names.is_empty() else { return }
  @fs.mkdir(destination, recursive=true, permission=0o700)
  for name in names {
    let from = "\{source}/\{name}"
    let to = "\{destination}/\{name}"
    @fs.write_binary(to, @fs.read_binary(from), create_mode=CreateNew)
  }
}

///|
async fn path_entry_exists_no_follow(path : String) -> Bool {
  let _ = @fs.kind(path, follow_symlink=false) catch {
    @os_error.OsError(NotFound, ..) => return false
    error => raise error
  }
  true
}

///|
async fn copy_artifact_tree(source : String, destination : String) -> Unit {
  for name in @fs.readdir(source, include_hidden=true) {
    let from = "\{source}/\{name}"
    let to = "\{destination}/\{name}"
    match @fs.kind(from, follow_symlink=false) {
      Directory => {
        @fs.mkdir(to)
        copy_artifact_tree(from, to)
      }
      Regular =>
        @fs.write_binary(to, @fs.read_binary(from), create_mode=CreateNew)
      _ =>
        fail(
          "cannot fork an artifact bundle containing a symlink or special file",
        )
    }
  }
}
