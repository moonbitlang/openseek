// Read the persisted Desktop format independently of the shared decoder.
// Fork tests inspect these rows while the caller still holds both locks.

///|
const WorktreeRecoveryPrefix = "refs/openseek/worktrees/"

///|
fn worktree_dir(repo : @pathx.Absolute, name : String) -> @pathx.Absolute {
  repo.join(".worktrees").join(name)
}

///|
fn worktrees_file(repo : @pathx.Absolute) -> @pathx.Absolute {
  @workspaces.store_root(repo).join("worktrees.json")
}

///|
priv struct DetachedRow {
  name : String
  recovery_ref : String
  base : String
  sessions : Array[String]
}

///|
impl FromJson for DetachedRow with fn from_json(json, path) {
  guard json
    is {
      "name": String(name),
      "recovery_ref": String(recovery_ref),
      "base": String(base),
      "sessions": sessions,
      ..
    } else {
    raise JsonDecodeError((path, "expected a detached worktree row"))
  }
  {
    name,
    recovery_ref,
    base,
    sessions: @json.from_json(sessions, path=path.add_key("sessions")),
  }
}

///|
impl ToJson for DetachedRow with fn to_json(self) {
  {
    "name": self.name,
    "recovery_ref": self.recovery_ref,
    "base": self.base,
    "sessions": self.sessions,
  }
}

///|
async fn fixture_rows(repo : @pathx.Absolute) -> Array[DetachedRow] {
  let text = @fsx.read_text(worktrees_file(repo).to_path())
  guard @json.parse(text) is { "worktrees": rows, .. } else {
    fail("missing worktrees array")
  }
  @json.from_json(rows)
}

///|
async fn write_fixture(repo : @pathx.Absolute, rows : Json) -> Unit {
  @fsx.ensure_dir(@workspaces.store_root(repo).to_path())
  let payload : Json = { "worktrees": rows }
  @fsx.write_text(worktrees_file(repo).to_path(), payload.stringify())
}

///|
async fn lock_worktrees_file(repo : @pathx.Absolute) -> @fsx.FileLock {
  @fsx.FileLock::acquire(worktrees_file(repo).to_path())
}
