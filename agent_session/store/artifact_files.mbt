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
const MaxForkFlatArtifactBytes : Int32 = 20 * 1024 * 1024

///|
async fn read_regular_file_capped(path : String, max_bytes : Int32) -> Bytes {
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  guard file.kind() is Regular else {
    fail(
      "cannot fork session artifacts containing a subdirectory, symlink, or special file",
    )
  }
  let size = file.size()
  guard size <= max_bytes.to_int64() else {
    fail("cannot fork session artifact exceeding 20 MiB")
  }
  let initial = if size <= 0L { 4096 } else { size.to_int() + 1 }
  let cap = if initial > max_bytes + 1 { max_bytes + 1 } else { initial }
  let buf = Buffer(capacity=cap)
  let chunk = FixedArray::make(65536, b'\x00')
  let mut total = 0
  for ;; {
    let remaining = max_bytes + 1 - total
    guard remaining > 0 else {
      fail("cannot fork session artifact exceeding 20 MiB")
    }
    let want = if remaining < chunk.length() {
      remaining
    } else {
      chunk.length()
    }
    let n = file.read_into(chunk.mut_view(end=want))
    if n == 0 {
      break
    }
    total += n
    guard total <= max_bytes else {
      fail("cannot fork session artifact exceeding 20 MiB")
    }
    buf.write_bytesview(Bytes::from_array(chunk[:n]))
  }
  buf.to_bytes()
}

///|
/// Copy flat durable artifacts from `source` to `destination`, skipping hidden
/// staging files (`.` prefix) and refusing subdirectories, symlinks, special
/// files, or files exceeding 20 MiB.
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
    let bytes = read_regular_file_capped(from, MaxForkFlatArtifactBytes)
    @fs.write_binary(to, bytes, create_mode=CreateNew, permission=0o600)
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
