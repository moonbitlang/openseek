///|
let session_dir_name : String = "sessions"

///|
/// Session files carry their id in the name so files collected out of their
/// directories — for cross-session visualization or comparison — stay
/// self-naming.
fn session_file_name(id : @agent_session.SessionId) -> String {
  "openseek_session-\{id.value()}.jsonl"
}

///|
/// The lock file carries no id suffix: it already lives inside the per-id
/// session directory, and it is transient local coordination that is never
/// collected alongside the jsonl.
let lock_file_name : String = "session.lock"

///|
/// Display titles live beside the append-only transcript. A
/// separate file lets a running session be renamed without rewriting history
/// or replacing the inode its engine is still appending to.
let title_file_name : String = "session-title"

///|
/// Native filesystem-backed collection of durable OpenSeek sessions.
///
/// A `SessionStore` owns a root path string plus an in-memory sync cache.
/// Under that root, each session is stored in `sessions/<id>/` with two files:
/// `openseek_session-<id>.jsonl` (a header line followed by append-only event
/// lines) and `session.lock`. The store is not a handle to one current
/// session; APIs that operate on a session either take a `SessionId` or a
/// `Session` carrying its id.
#derive(Debug)
struct SessionStore {
  root : String
  // The last session value this store instance loaded from or persisted to
  // disk, per id, with the file fingerprint at that moment. Purely an
  // optimization: it lets the stale-snapshot check skip re-reading the whole
  // file on the common append path. Never required for correctness — a
  // missing or mismatching mark falls back to the full comparison.
  marks : Map[String, DurableMark]
}

///|
#derive(Debug)
priv struct DurableMark {
  session : @agent_session.Session
  fingerprint : FileFingerprint
}

///|
/// Metadata that changes whenever the session file is visibly touched. Size
/// catches every append (the file grows). mtime catches rewrites. ctime —
/// which user space cannot set, unlike mtime — additionally changes on every
/// data write and is freshly stamped by the kernel on the inode a rename
/// installs, so even a rewrite forged to preserve size and mtime does not
/// reproduce it.
#derive(Debug, Eq)
priv struct FileFingerprint {
  size : Int64
  mtime_seconds : Int64
  mtime_nanoseconds : Int32
  ctime_seconds : Int64
  ctime_nanoseconds : Int32
}

///|
/// Construct a store rooted at `root`.
///
/// This does not touch the filesystem and therefore does not validate that the
/// directory exists, is writable, or is a directory. Files and directories are
/// created lazily by `create`, `append`, or `compact`. Read-only operations
/// treat a missing `root/sessions` directory as an empty store where that makes
/// sense.
pub fn SessionStore::SessionStore(root : String) -> SessionStore {
  { root, marks: Map([]), }
}

///|
fn validate_session_id(id : @agent_session.SessionId) -> Unit raise {
  match id.value() {
    "" => fail("session id must not be empty")
    value if value.contains("/") || value.contains("\\") =>
      fail("session id must not contain path separators: \{value}")
    // A NUL truncates the path at the C boundary, silently mapping distinct
    // ids onto one directory.
    value if value.contains("\u{0}") =>
      fail("session id must not contain a NUL character")
    "." | ".." => fail("session id must not be `.` or `..`")
    _ => ()
  }
}

///|
fn SessionStore::sessions_dir(self : SessionStore) -> String {
  "\{self.root}/\{session_dir_name}"
}

///|
fn SessionStore::session_dir(
  self : SessionStore,
  id : @agent_session.SessionId,
) -> String raise {
  validate_session_id(id)
  "\{self.sessions_dir()}/\{id.value()}"
}

///|
fn SessionStore::session_file_path(
  self : SessionStore,
  id : @agent_session.SessionId,
) -> String raise {
  "\{self.session_dir(id)}/\{session_file_name(id)}"
}

///|
fn SessionStore::lock_path(
  self : SessionStore,
  id : @agent_session.SessionId,
) -> String raise {
  "\{self.session_dir(id)}/\{lock_file_name}"
}

///|
fn SessionStore::title_path(
  self : SessionStore,
  id : @agent_session.SessionId,
) -> String raise {
  "\{self.session_dir(id)}/\{title_file_name}"
}

///|
fn header_line(session : @agent_session.Session) -> String {
  let header : @session_log.SessionFileHeader = {
    id: session.id().value(),
    system_prompt: session.system_prompt(),
  }
  "\{Json(header).stringify()}\n"
}

///|
fn events_jsonl(events : @vector.Vector[@agent_session.SessionEvent]) -> String {
  let builder = StringBuilder()
  for event in events {
    let line = ToJson::to_json(event).stringify()
    builder <+ "\{line}\n"
  }
  builder.to_string()
}

///|
/// The complete durable form of a session: one header line followed by one
/// line per event.
fn session_file_text(session : @agent_session.Session) -> String {
  "\{header_line(session)}\{events_jsonl(session.events())}"
}

///|
fn check_contiguous_sequences(
  events : @vector.Vector[@agent_session.SessionEvent],
) -> Unit raise {
  events.eachi((index, event) => {
    if event.sequence() != index + 1 {
      fail(
        "session event log sequence mismatch: expected \{index + 1}, found \{event.sequence()}",
      )
    }
  })
}

///|
/// A session rebuilt from durable text, plus whether that text ends in an
/// unterminated final record — a torn write from a crash mid-append, or a
/// record missing only its newline. Either way the next durable write must
/// rewrite the file instead of appending, or the new record would glue onto
/// the unterminated tail.
priv struct ParsedSessionFile {
  session : @agent_session.Session
  needs_tail_repair : Bool
}

///|
/// Rebuild a session from the durable single-file form: the first line must
/// be a header record, every following non-blank line must decode as an
/// event, and event sequences must be contiguous from 1.
///
/// The only tolerated deviation is an unterminated final record. A crash can
/// tear the last append mid-line, and refusing to load would make the whole
/// session unresumable over bytes no writer ever committed. A torn final
/// record is dropped; a final record that decodes but merely lacks its
/// newline is kept. Both are reported via `needs_tail_repair` so writers can
/// rewrite. The rule is uniform: in a zero-event file the header is the final
/// record, so a decodable header without its newline also loads (and gets
/// repaired). A bad line *followed by more lines* (or by a final newline) is
/// interior corruption, not a torn append, and still fails the load.
fn parse_session_file(
  requested_id : @agent_session.SessionId,
  text : String,
) -> ParsedSessionFile raise {
  let (first, rest) = match text.split_once("\n") {
    Some((first, rest)) => (first, rest)
    None => (text, "")
  }
  let header_json = @json.parse(first) catch {
    error =>
      fail(
        "session file for \{requested_id.value()} does not start with a header line: \{error}",
      )
  }
  let header = match @session_log.classify_header(header_json) {
    Header(header) => header
    UnsupportedVersion(version) =>
      fail(
        "session file for \{requested_id.value()} uses unsupported session file version \{version}; this build reads version 1",
      )
    NotHeader =>
      fail(
        "session file for \{requested_id.value()} does not start with a header record",
      )
  }
  if header.id != requested_id.value() {
    fail(
      "session header id mismatch: requested \{requested_id.value()}, found \{header.id}",
    )
  }
  let ends_with_newline = text.has_suffix("\n")
  let segments = rest.split("\n").collect()
  let decoded : Array[@agent_session.SessionEvent] = []
  for index, line in segments {
    if line.is_blank() {
      continue
    }
    let unterminated_last = index == segments.length() - 1 && !ends_with_newline
    let event : @agent_session.SessionEvent = @json.from_json(@json.parse(line)) catch {
      error => if unterminated_last { continue } else { raise error }
    }
    decoded.push(event)
  }
  let events = @vector.from_array(decoded)
  check_contiguous_sequences(events)
  {
    session: Session(
      SessionId(header.id),
      system_prompt=header.system_prompt,
      events~,
    ),
    needs_tail_repair: !ends_with_newline,
  }
}

///|
async fn read_session_file(
  store : SessionStore,
  id : @agent_session.SessionId,
) -> ParsedSessionFile {
  parse_session_file(id, @fs.read_text(store.session_file_path(id)))
}

///|
/// The fingerprint of the file at `path`, or `None` when it cannot be
/// stat-ed. Two equal fingerprints mean the file was not visibly touched
/// between them.
async fn file_fingerprint(path : String) -> FileFingerprint? {
  let file = @fs.open(path, mode=ReadOnly) catch { _ => return None }
  defer file.close()
  let size = file.size() catch { _ => return None }
  let mtime = file.mtime() catch { _ => return None }
  let mtime_seconds = mtime.sec()
  let mtime_nanoseconds = mtime.subsec_nanos()
  let ctime = file.ctime() catch { _ => return None }
  let ctime_seconds = ctime.sec()
  let ctime_nanoseconds = ctime.subsec_nanos()
  Some({
    size,
    mtime_seconds,
    mtime_nanoseconds,
    ctime_seconds,
    ctime_nanoseconds,
  })
}

///|
/// Remember `session` as the value this store last synced with disk for its
/// id. Called with the write lock (or the shared read lock) held, so the
/// fingerprint taken here describes exactly the bytes that were just written
/// or read. Best-effort: a failed stat only costs the fast path.
async fn record_mark(
  store : SessionStore,
  session : @agent_session.Session,
) -> Unit {
  let path = store.session_file_path(session.id()) catch { _ => return }
  match file_fingerprint(path) {
    Some(fingerprint) =>
      store.marks[session.id().value()] = { session, fingerprint, }
    None => store.marks.remove(session.id().value())
  }
}

///|
/// Verify that `session` still matches the durable state, and report whether
/// the durable file ends in an unterminated record that the next write must
/// repair. A missing file is current only for an empty snapshot.
///
/// Fast path: when `session` is physically the exact value this store last
/// loaded from or persisted to disk, and the file fingerprint is unchanged
/// since that sync, the durable state cannot have diverged — the full
/// read/parse/compare is skipped, turning the per-append cost from O(file)
/// to O(1). Any mismatch, and any snapshot this store did not hand out,
/// falls through to the full comparison, so the guarantees are unchanged.
async fn ensure_session_is_current(
  store : SessionStore,
  session : @agent_session.Session,
) -> Bool {
  if store.marks.get(session.id().value()) is Some(mark) &&
    physical_equal(mark.session, session) &&
    file_fingerprint(store.session_file_path(session.id())) is Some(fingerprint) &&
    fingerprint == mark.fingerprint {
    // The store only ever syncs newline-terminated text, so an unchanged file
    // needs no tail repair.
    return false
  }
  let parsed = read_session_file(store, session.id()) catch {
    @os_error.OsError(NotFound, ..) => {
      if session.last_sequence() != 0 {
        fail(
          "stale session snapshot for \{session.id().value()}: no durable session file, in-memory last sequence \{session.last_sequence()}",
        )
      }
      return false
    }
    error => raise error
  }
  let persisted = parsed.session
  if persisted.system_prompt() != session.system_prompt() ||
    events_jsonl(persisted.events()) != events_jsonl(session.events()) {
    fail("stale session snapshot for \{session.id().value()}")
  }
  parsed.needs_tail_repair
}

///|
/// Persist one new event for `session`. The common case is a single
/// `O_APPEND` write of one line. The first durable write for a session (no
/// file yet) instead writes the header line and the first event atomically,
/// so a session file can never exist without its header. When the durable
/// tail is unterminated (`repair_tail`), appending would glue the new record
/// onto the torn bytes, so the whole file is rewritten atomically from the
/// snapshot — which discards the uncommitted tail and includes the new event.
/// Callers hold the exclusive session lock and have already verified the
/// snapshot is current, so for the missing-file and repair cases `session`
/// contains exactly the events being persisted.
async fn persist_event(
  store : SessionStore,
  session : @agent_session.Session,
  event : @agent_session.SessionEvent,
  repair_tail~ : Bool,
) -> Unit {
  let path = store.session_file_path(session.id())
  if !repair_tail && @fs.exists(path) {
    // `sync=Data` (fdatasync) is the durability policy for event appends: a
    // returned append survives an OS crash, not just a process crash. It is
    // also the `write_text` default today — stated explicitly so the policy
    // does not silently follow an upstream default change.
    @fs.write_text(
      path,
      ToJson::to_json(event).stringify() + "\n",
      create_mode=OpenOrCreate,
      append=true,
      sync=Data,
    )
  } else {
    write_text_atomic(
      path,
      session_file_text(session),
      dirs=store.session_dir_chain(session.id()),
    )
  }
}

///|
/// Atomically replace `path` with `text`, then make the result durable by
/// syncing `dirs` innermost-first.
///
/// The temp file is flushed (`sync=Data`) before the rename, so the rename
/// can never install a file whose data blocks are still unwritten. The
/// directory syncs are what make the rename — and, for a brand-new session,
/// the directory entries above it — survive a power loss. The writer that
/// claims durability syncs the whole chain itself rather than trusting
/// whichever process happened to `mkdir` the directories moments earlier.
/// Syncs are best-effort: on filesystems or platforms where a directory
/// cannot be opened or synced, crash-consistency degrades only for power
/// loss, never for process crashes.
async fn write_text_atomic(
  path : String,
  text : String,
  dirs~ : Array[String],
) -> Unit {
  let tmp_path = "\{path}.tmp"
  @fs.write_text(tmp_path, text, create_mode=CreateOrTruncate, sync=Data)
  @fs.rename(tmp_path, path, replace=true)
  for dir in dirs {
    sync_dir_best_effort(dir)
  }
}

///|
/// The directory chain whose entries a durable session write depends on,
/// innermost first: the session directory (holds the file), `sessions/`
/// (holds the session directory), and the root (holds `sessions/`). The
/// root's own entry lives in its parent, outside the store's ownership.
fn SessionStore::session_dir_chain(
  self : SessionStore,
  id : @agent_session.SessionId,
) -> Array[String] raise {
  [self.session_dir(id), self.sessions_dir(), self.root]
}

///|
async fn sync_dir_best_effort(dir : String) -> Unit {
  let file = @fs.open(dir, mode=ReadOnly) catch { _ => return }
  defer file.close()
  file.sync() catch {
    _ => ()
  }
}

///|
async fn ensure_dir_exists(dir : String, attempts~ : Int32 = 4) -> Unit {
  if @fs.exists(dir) {
    return
  }
  @fs.mkdir(dir, recursive=true) catch {
    @os_error.OsError(AlreadyExists, ..) if attempts > 0 =>
      ensure_dir_exists(dir, attempts=attempts - 1)
    error => if @fs.exists(dir) { () } else { raise error }
  }
}

///|
async fn ensure_session_dir(
  store : SessionStore,
  id : @agent_session.SessionId,
) -> Unit {
  ensure_dir_exists(store.session_dir(id))
}

///|
async fn[T] with_session_lock(
  store : SessionStore,
  id : @agent_session.SessionId,
  kind : @fs.Lock,
  body : async () -> T,
) -> T {
  let file = @fs.open(
    store.lock_path(id),
    mode=ReadWrite,
    create_mode=OpenOrCreate,
  )
  defer file.close()
  file.lock(kind)
  defer file.unlock()
  body()
}

///|
async fn[T] with_existing_session_lock(
  store : SessionStore,
  id : @agent_session.SessionId,
  kind : @fs.Lock,
  body : async () -> T,
) -> T {
  let dir = store.session_dir(id)
  if !@fs.exists(dir) {
    return body()
  }
  with_session_lock(store, id, kind, body)
}

///|
/// Return whether the directory for `id` exists.
///
/// This checks only `root/sessions/<id>/`; it does not require the session
/// jsonl file to exist and does not validate that the session is loadable.
/// Invalid ids raise before any filesystem probe, rather than being silently
/// treated as absent.
pub async fn SessionStore::exists(
  self : SessionStore,
  id : @agent_session.SessionId,
) -> Bool {
  @fs.exists(self.session_dir(id))
}

///|
/// Return the absolute or relative path to a session's
/// `openseek_session-<id>.jsonl` file.
///
/// The path is formed from the store root and `id`; the file is not opened and
/// may not exist. Invalid ids raise. This helper exists for read-only tooling,
/// such as the visualizer server, that wants to stream the raw session file
/// without duplicating the store layout rules.
pub fn SessionStore::session_file(
  self : SessionStore,
  id : @agent_session.SessionId,
) -> String raise {
  self.session_file_path(id)
}

///|
/// The saved base prompt, before adding the session's runtime context.
pub fn SessionStore::base_prompt_file(
  self : SessionStore,
  id : @agent_session.SessionId,
) -> String raise {
  "\{self.session_dir(id)}/system-prompt.md"
}

///|
/// Older sessions may have no saved base prompt.
pub async fn SessionStore::read_base_prompt(
  self : SessionStore,
  id : @agent_session.SessionId,
) -> String? {
  Some(@fs.read_text(self.base_prompt_file(id))) catch {
    @os_error.OsError(NotFound, ..) => None
    error => raise error
  }
}

///|
/// Copy the session `source` into the new session `fork` and return it.
///
/// The copy is `Session::fork` of the source as it is durably recorded now —
/// read under the source's shared lock, so it is one consistent log even
/// while another process appends to it — and carries the source's display
/// title and model. The scratch/artifact subtree is copied so inherited file references
/// resolve to independent files. Predictions, job logs, and other scratch
/// files are the source's own working state and are not copied.
/// Sub-run sessions are not copied either, and nothing
/// records which session the fork came from: a sub-run the copied history
/// names as `sr-N` is looked up under the fork's id by every reader, where it
/// is missing — or, once the fork has run its own `sr-N`, a different run.
///
/// `system_prompt` is the fork's own. A prompt names the session's scratch
/// directory, which is a different directory for the fork, so the source's
/// prompt is never inherited: the caller builds the one a new session in the
/// fork's environment would get. If supplied, `base_prompt` is saved alongside
/// the transcript so future forks can build their own prompts from it.
///
/// `notice`, when given, is appended after the copied history as a runtime
/// notice: the model reads it before the fork's first prompt.
///
/// `fork` must not exist, in the sense `exists` and `list` give the word: no
/// directory for the id, with or without a session file in it. A directory
/// left by an interrupted creation may hold a title, scratch files, or job
/// logs, and a fork written into it would silently adopt them. Creating the
/// directory is what claims the id: of two callers naming the same new id
/// one creates it and the other is refused, whatever the first then does.
/// The session file is still checked under the fork's exclusive lock, for a
/// writer that adopts an existing directory — a session started under this
/// id — and got there first. The call raises for a source that does not
/// load, for the reasons `Session::fork` raises, on invalid ids, and on
/// filesystem or lock failures.
///
/// The session file is the last thing written, so a fork that raises midway
/// never leaves a loadable session behind; the directory it leaves holds the
/// id, and a retry needs another one.
pub async fn SessionStore::fork(
  self : SessionStore,
  source : @agent_session.SessionId,
  fork : @agent_session.SessionId,
  through? : Int32,
  system_prompt~ : String,
  base_prompt? : String,
  notice? : String,
) -> @agent_session.Session {
  let copy = self.load(source).fork(fork, system_prompt~, through?)
  let copy = match notice {
    Some(notice) =>
      copy.append(
        Runtime(RuntimeNotice(notice)),
        unix_ms=@env.now().reinterpret_as_int64(),
      )
    None => copy
  }
  let title = self.title(source)
  let model = self.model(source)
  @fs.mkdir(self.session_dir(fork), recursive=true) catch {
    @os_error.OsError(AlreadyExists, ..) =>
      fail("session \{fork.value()} already exists")
    error => raise error
  }
  let source_files = self.artifact_dir(source)
  if @fs.exists(source_files) {
    validate_artifact_directory(self.scratch_dir(source), source_files)
    let destination = self.artifact_dir(fork)
    @fs.mkdir(destination, recursive=true, permission=0o700)
    copy_artifact_tree(source_files, destination)
  }
  with_session_lock(self, fork, Exclusive, () => {
    let path = self.session_file_path(fork)
    guard !@fs.exists(path) else {
      fail("session \{fork.value()} already exists")
    }
    let dirs = self.session_dir_chain(fork)
    // The session file goes last: it is what makes the id a session, so a
    // write that fails before it leaves a directory nothing loads rather
    // than a fork that exists without its title.
    let title = title.unwrap_or_else(() => snapshot_default_title(copy))
    if !title.is_empty() {
      write_text_atomic(self.title_path(fork), title, dirs~)
    }
    if model is Some(model) {
      write_text_atomic(self.model_path(fork), session_model_text(model), dirs~)
    }
    if base_prompt is Some(text) {
      write_text_atomic(self.base_prompt_file(fork), text, dirs~)
    }
    write_text_atomic(path, session_file_text(copy), dirs~)
    record_mark(self, copy)
  })
  copy
}

///|
/// Human-facing metadata for one session directory.
///
/// A listing row is intentionally lighter than a loaded session. It can be
/// built without replaying the full event log, so it is suitable for pickers
/// and `--session-list`. A row can also represent a damaged directory: in that
/// case timestamp may be `None` and first prompt may be empty.
#derive(Debug)
struct SessionListing {
  id : @agent_session.SessionId
  last_active_unix_seconds : Int64?
  first_prompt : String
  title : String?
}

///|
/// Return the listed session id.
///
/// Pass this id to `load`, `exists`, or `session_file` when the caller chooses
/// this row.
pub fn SessionListing::id(self : SessionListing) -> @agent_session.SessionId {
  self.id
}

///|
/// Return the listing timestamp in unix seconds.
///
/// This is the modification time of the session's jsonl file. `None` means
/// the file could not be stat-ed — a damaged directory or one written by an
/// incompatible layout. The value is for sorting/display and is not a durable
/// session field.
pub fn SessionListing::last_active_unix_seconds(
  self : SessionListing,
) -> Int64? {
  self.last_active_unix_seconds
}

///|
/// Return the first user prompt found near the start of the event log.
///
/// The value is a display label, not a validated session field. It is `""` when
/// no user event is found within the scan limit, when the session file cannot
/// be read, or when the session directory is damaged.
pub fn SessionListing::first_prompt(self : SessionListing) -> String {
  self.first_prompt
}

///|
/// Return the saved title, or `None` when no title has been initialized.
pub fn SessionListing::title(self : SessionListing) -> String? {
  self.title
}

///|
/// Read a session's saved display title. A missing sidecar means the title
/// has yet to be initialized. Malformed or unreadable metadata raises.
pub async fn SessionStore::title(
  self : SessionStore,
  id : @agent_session.SessionId,
) -> String? {
  let text = @fs.read_text(self.title_path(id)) catch {
    @os_error.OsError(NotFound, ..) => return None
    error => raise error
  }
  let title = text.trim().to_owned()
  guard !title.is_empty() else { fail("session title must not be blank") }
  Some(title)
}

///|
/// Persist a display title without touching the append-only transcript. The
/// title file is atomically replaced under the session lock, so concurrent
/// readers see either complete value and a running engine may continue
/// appending to its existing JSONL inode.
///
/// When `expected` is omitted, the title is written unconditionally (e.g. a
/// manual rename). When `expected` is provided, the write acts as a
/// compare-and-swap: it succeeds only when no title is saved yet or the saved
/// title equals `expected` (trimmed), returning `false` otherwise so an
/// automatic title never overwrites a manual rename.
pub async fn SessionStore::set_title(
  self : SessionStore,
  id : @agent_session.SessionId,
  title : String,
  expected? : String,
) -> Bool {
  let title = title.trim().to_owned()
  guard !title.is_empty() else { fail("session title must not be blank") }
  guard @fs.exists(self.session_file_path(id)) else {
    fail("session \{id.value()} does not exist")
  }
  with_session_lock(self, id, Exclusive, () => {
    if expected is Some(expected) {
      let expected = expected.trim().to_owned()
      let matches = match self.title(id) {
        None => true
        Some(current) => !expected.is_empty() && current == expected
      }
      guard matches else { return false }
    }
    write_text_atomic(
      self.title_path(id),
      title,
      dirs=self.session_dir_chain(id),
    )
    true
  })
}

///|
/// Lines scanned from the front of a session file while looking for the first
/// user prompt, not counting the header line. The agent appends the user turn
/// as a session's first event, so this is normally one line; the cap keeps a
/// pathological log from turning a listing into a full read.
let first_prompt_scan_limit : Int32 = 50

///|
/// The first user prompt recorded in the session file at `path`, or `""` when
/// none is found within the scan limit (or the file cannot be read). Streams
/// line by line instead of loading the session: a listing only needs a
/// label, and long or compacted histories should not make `--session-list`
/// deserialize every event ever appended.
async fn first_prompt_in_log(path : String) -> String {
  let file = @fs.open(path, mode=ReadOnly) catch { _ => return "" }
  defer file.close()
  // The first line is the session header; the prompt scan starts after it.
  let _ = file.text.read_until("\n") catch { _ => return "" }
  for _ in 0..<first_prompt_scan_limit {
    let next = file.text.read_until("\n") catch { _ => return "" }
    guard next is Some(line) else { break }
    if line.is_blank() {
      continue
    }
    let event : @agent_session.SessionEvent = @json.from_json(@json.parse(line)) catch {
      _ => return ""
    }
    if event.item() is User(message) {
      let content = message.content()
      return @session_title.preview_text(
        content.text(),
        has_image=!content.is_text_only(),
      )
    }
  }
  ""
}

///|
/// Order stamped rows newest-first by `(seconds, nanoseconds)`, ignoring the
/// row payload in tuple position 0.
fn[T] stamped_newest_first(
  a : (T, Int64, Int32),
  b : (T, Int64, Int32),
) -> Int32 {
  let (_, a_seconds, a_nanoseconds) = a
  let (_, b_seconds, b_nanoseconds) = b
  // Compared field by field rather than as a tuple: this is a `sort_by`
  // comparator, so it runs O(n log n) times per listing and must not build a
  // pair on every call.
  if b_seconds != a_seconds {
    b_seconds.compare(a_seconds)
  } else {
    b_nanoseconds.compare(a_nanoseconds)
  }
}

///|
/// List sessions with picker-friendly metadata, most recently active first.
///
/// This scans each session directory for timestamps and a first prompt label,
/// but it does not replay whole histories and does not require loadability.
/// Damaged directories remain visible with `last_active_unix_seconds=None` and
/// `first_prompt=""`, ordered after timestamped rows. Use `latest` when the
/// caller needs the newest session that can actually be loaded.
pub async fn SessionStore::listings(
  self : SessionStore,
) -> Array[SessionListing] {
  let stamped : Array[(SessionListing, Int64, Int32)] = []
  let unreadable : Array[SessionListing] = []
  for id in self.list() {
    let path = self.session_file_path(id) catch { _ => continue }
    let stamp = @fs.mtime(path) catch {
      // A child's session claimed for it but not yet recorded is a
      // reserved id, not a session.
      @os_error.OsError(NotFound, ..) if self.only_claimed(id) => continue
      _ => {
        unreadable.push({
          id,
          last_active_unix_seconds: None,
          first_prompt: "",
          title: self.title(id),
        })
        continue
      }
    }
    let seconds = stamp.sec()
    let nanoseconds = stamp.subsec_nanos()
    stamped.push(
      (
        {
          id,
          last_active_unix_seconds: Some(seconds),
          first_prompt: first_prompt_in_log(path),
          title: self.title(id),
        },
        seconds,
        nanoseconds,
      ),
    )
  }
  // Most recently active first.
  stamped.sort_by(stamped_newest_first)
  [ for entry in stamped => entry.0 ]..append(unreadable)
}

///|
/// The most recently active session id that can actually be resumed, or
/// `None` for an empty store.
///
/// Recency is the session file's modification time, which the single-file
/// layout touches on every append. Candidates are probed newest-first with a
/// real `load`: a directory can stat fine yet hold a corrupt file, and
/// resuming demands a loadable conversation — one broken directory must not
/// make every older, valid session unresumable. In the common case the newest
/// candidate loads and the probe costs one load.
pub async fn SessionStore::latest(
  self : SessionStore,
) -> @agent_session.SessionId? {
  let stamped : Array[(@agent_session.SessionId, Int64, Int32)] = []
  for id in self.list() {
    let stamp = @fs.mtime(self.session_file_path(id)) catch { _ => continue }
    let seconds = stamp.sec()
    let nanoseconds = stamp.subsec_nanos()
    stamped.push((id, seconds, nanoseconds))
  }
  // Newest first.
  stamped.sort_by(stamped_newest_first)
  for (id, _, _) in stamped {
    let _ = self.load(id) catch { _ => continue }
    return Some(id)
  }
  None
}

///|
/// Load one persisted session selected by `id`.
///
/// A `SessionStore` is a directory-backed collection, not a handle to one
/// current session. For a store rooted at `root`, the id selects the files
/// under `root/sessions/<id>/`: `openseek_session-<id>.jsonl` and
/// `session.lock`.
///
/// `load` validates the id before constructing paths, takes a shared lock when
/// the session directory already exists, reads the session jsonl file,
/// checks that the header line's id is exactly the requested id, parses and
/// replays every event line, and checks that event sequence numbers are
/// contiguous. The returned value is a rebuilt immutable `Session`.
///
/// `load` never chooses a session implicitly and never mutates the store. Use
/// `list` or `listings` when presenting choices, or `latest` when implementing
/// "resume the newest session", then pass the chosen id to `load`.
///
/// One deviation is tolerated: an unterminated final record — a torn write
/// from a crash mid-append. The torn bytes are dropped (or kept, when the
/// record is complete and only its newline is missing) so the session stays
/// resumable; `load` itself never mutates the file, and the next `append` or
/// `compact` repairs the tail on disk.
///
/// The call raises if the id is invalid, the file cannot be read (including a
/// missing file), the header line is absent or malformed, or any event line
/// other than an unterminated final record is invalid.
pub async fn SessionStore::load(
  self : SessionStore,
  id : @agent_session.SessionId,
) -> @agent_session.Session {
  with_existing_session_lock(self, id, Shared, () => {
    let parsed = read_session_file(self, id)
    // A torn file must keep taking the full path so the next write repairs it.
    if !parsed.needs_tail_repair {
      record_mark(self, parsed.session)
    }
    parsed.session
  })
}

///|
/// Append one item to a durable session and return the new session value.
///
/// The input `session` is the caller's current in-memory snapshot. `append`
/// ensures the directory exists, takes an exclusive lock, loads the durable
/// snapshot, and verifies that it matches the supplied snapshot. If another
/// writer has already changed the session, this raises a stale-snapshot error
/// instead of forking the log.
///
/// On success the item is assigned the next sequence number and the current
/// wall-clock timestamp, one JSONL line is appended to
/// `openseek_session-<id>.jsonl`, and the new immutable `Session` is
/// returned. The
/// first append for a session id creates the file, writing the header line and
/// the first event together. The first user prompt initializes a missing title.
/// When a crash left the durable tail unterminated, the append rewrites the
/// file atomically, repairing the tail as it persists the new event.
/// The input session is unchanged.
pub async fn SessionStore::append(
  self : SessionStore,
  session : @agent_session.Session,
  item : @agent_session.SessionItem,
) -> @agent_session.Session {
  ensure_session_dir(self, session.id())
  with_session_lock(self, session.id(), Exclusive, () => {
    let repair_tail = ensure_session_is_current(self, session)
    let events = session.events()
    let (next, event) = session.append_event(
      item,
      unix_ms=@env.now().reinterpret_as_int64(),
    )
    persist_event(self, next, event, repair_tail~)
    if item is User(message) &&
      events.length() < first_prompt_scan_limit &&
      first_title_content(session) is None {
      self.initialize_title(
        session.id(),
        default_title_from_content(message.content()),
      )
    }
    record_mark(self, next)
    next
  })
}

///|
/// Append a validated summary event to a durable session.
///
/// This has the same stale-snapshot and locking behavior as `append`, but the
/// item is created by `Session::summary_item`. `content` must be non-blank,
/// `from_sequence` must be positive, `to_sequence` must be at least
/// `from_sequence`, and the range must already exist in the supplied session.
///
/// The covered raw events remain in the session jsonl file; only
/// `Session::chat_messages` applies the compaction by skipping covered earlier
/// events and emitting the summary. On success, the returned session includes
/// the new `Summary` event with a wall-clock timestamp.
pub async fn SessionStore::compact(
  self : SessionStore,
  session : @agent_session.Session,
  content~ : String,
  from_sequence~ : Int32,
  to_sequence~ : Int32,
) -> @agent_session.Session {
  ensure_session_dir(self, session.id())
  with_session_lock(self, session.id(), Exclusive, () => {
    let repair_tail = ensure_session_is_current(self, session)
    let (next, event) = session.append_event(
      session.summary_item(content~, from_sequence~, to_sequence~),
      unix_ms=@env.now().reinterpret_as_int64(),
    )
    persist_event(self, next, event, repair_tail~)
    record_mark(self, next)
    next
  })
}

///|
/// Return the prospective job directory without creating a session. The
/// runtime creates it on first execution, after the first durable append.
/// Logs move with archives and are removed with explicit session deletion.
pub fn SessionStore::job_logs_dir(
  self : SessionStore,
  id : @agent_session.SessionId,
) -> String raise {
  "\{self.session_dir(id)}/jobs"
}

///|
/// Where a subagent session's captured report is kept, beside its
/// transcript and for as long as the session is. Prospective: nothing is
/// created here.
pub fn SessionStore::report_file(
  self : SessionStore,
  id : @agent_session.SessionId,
) -> String raise {
  "\{self.session_dir(id)}/report.json"
}

///|
/// Keep a subagent session's captured `report` at `report_file`: written to
/// a sibling and renamed into place, then the directories synced, so a
/// reader never sees half of one and a returned save survives a crash.
pub async fn SessionStore::save_report(
  self : SessionStore,
  id : @agent_session.SessionId,
  report : Json,
) -> Unit {
  write_text_atomic(
    self.report_file(id),
    report.stringify(),
    dirs=self.session_dir_chain(id),
  )
}

///|
/// Prospective absolute scratch path; does not materialize a new session.
pub async fn SessionStore::scratch_dir(
  self : SessionStore,
  id : @agent_session.SessionId,
) -> String {
  @workspace_path.resolve(@fs.realpath("."), "\{self.session_dir(id)}/scratch")
}

///|
/// Prospective absolute directory for transient subagent result transport files;
/// does not materialize a new session.
pub async fn SessionStore::subagent_results_dir(
  self : SessionStore,
  id : @agent_session.SessionId,
) -> String {
  @workspace_path.resolve(
    @fs.realpath("."),
    "\{self.session_dir(id)}/subagent-results",
  )
}

///|
/// Prospective absolute directory for saved MCP image outputs;
/// does not materialize a new session.
pub async fn SessionStore::mcp_images_dir(
  self : SessionStore,
  id : @agent_session.SessionId,
) -> String {
  @workspace_path.resolve(
    @fs.realpath("."),
    "\{self.session_dir(id)}/mcp-images",
  )
}

///|
/// Return the prospective path of a session's instruction inbox without
/// creating anything: the file a running child reads the instructions its
/// launcher posts (see `agent_subrun/inbox`). It lives in the session's own
/// directory, so it moves with archives and is removed with the session.
pub fn SessionStore::inbox_path(
  self : SessionStore,
  id : @agent_session.SessionId,
) -> String raise {
  "\{self.session_dir(id)}/inbox.jsonl"
}
