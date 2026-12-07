// Deliberate exports with no in-repo production consumer (see
// shrink_package.md): test seams, round-trip/protocol surface, and
// future-proof API kept on purpose. Each entry documents its reason.

///|
/// Persist a complete session snapshot, replacing prior contents for its id.
///
/// `create` ensures the session directory exists, takes an exclusive lock, and
/// atomically rewrites `openseek_session-<id>.jsonl` (write to a temp file,
/// then rename). Use it for new sessions, fixtures, import tools, or deliberate
/// full rewrites. An existing title is preserved, and a missing title is
/// initialized from the first prompt. For ordinary agent progress, `append`
/// preserves stale-snapshot detection and writes only one new event.
///
/// The call raises on invalid ids, filesystem errors, JSON encoding/write
/// failures, or lock failures.
pub async fn SessionStore::create(
  self : SessionStore,
  session : @agent_session.Session,
) -> Unit {
  ensure_session_dir(self, session.id())
  with_session_lock(self, session.id(), Exclusive, () => {
    write_text_atomic(
      self.session_file_path(session.id()),
      session_file_text(session),
      dirs=self.session_dir_chain(session.id()),
    )
    self.initialize_title(session.id(), snapshot_default_title(session))
    record_mark(self, session)
  })
}

///|
/// List known session ids under `root/sessions`, sorted by directory name.
///
/// This lists session directories only — stray non-directory entries such as
/// macOS `.DS_Store` or Windows `Thumbs.db` are ignored. It does not open
/// session files, parse logs, or check loadability. A missing `root/sessions`
/// directory returns an empty array. Other filesystem errors raise. Returned
/// ids are raw directory names wrapped as `SessionId`.
pub async fn SessionStore::list(
  self : SessionStore,
) -> Array[@agent_session.SessionId] {
  let dir = self.sessions_dir()
  let names = @fs.readdir(dir, sort=true) catch {
    @os_error.OsError(NotFound, ..) => []
    error => raise error
  }
  let ids : Array[@agent_session.SessionId] = []
  for name in names {
    if name == "." || name == ".." {
      continue
    }
    let is_dir = (@fs.kind("\{dir}/\{name}") is Directory) catch {
      @os_error.OsError(NotFound, ..) => false
      error => raise error
    }
    if is_dir {
      ids.push(SessionId(name))
    }
  }
  ids
}

///|
/// Return the root path passed to `SessionStore(root)`.
///
/// The returned string is not canonicalized. It may be relative or absolute,
/// and no filesystem check is performed by this accessor.
pub fn SessionStore::root(self : SessionStore) -> String {
  self.root
}
