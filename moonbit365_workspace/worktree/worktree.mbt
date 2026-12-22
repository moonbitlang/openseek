// Worktrees of a registered workspace: isolated checkouts under
// `<workspace>/.worktrees/<name>` where conversations work on a detached
// HEAD of their own — a worktree is an execution environment, created for
// the conversation that chose it and held by every conversation bound to it
// — while the durable record stays in the host's metadata directory.
// worktrees.json remembers each worktree's recovery ref, base commit and
// bound conversations. Checkout paths are derived from names.

///|
/// Debug is what the host boundary logs: proton renders a failed handler's
/// error through `Repr`, which prints only an opaque `<...: ...>` placeholder
/// for types without it — swallowing the one string that says what failed.
#derive(Debug)
pub(all) suberror WorktreeError {
  WorktreeError(String)
}

///|
impl Show for WorktreeError with fn output(self, logger) {
  match self {
    WorktreeError(message) => logger.write_string(message)
  }
}

///|
const WorktreesFile = "worktrees.json"

///|
const WorktreesDirName = ".worktrees"

///|
/// Legacy desktop branches remain reserved when allocating worktree names.
const WorktreeBranchPrefix = "openseek/"

///|
/// Registry reads and read-modify-write mutations share one process-wide
/// lock, exactly like `workspaces.json` — without it two concurrent
/// create/remove operations could both read the same old list and let the
/// later write silently erase the earlier one. And exactly like
/// `workspaces.json`, it orders this process only: each operation that
/// rewrites a workspace's registry also holds `lock_worktrees_file` across its
/// read and its write, while reads rely on the save being atomic.
let worktree_registry_lock : @async.Mutex = Mutex()

///|
/// The cross-process half of a registry mutation in `workspace`, taken after
/// `worktree_registry_lock` and before the registry is read.
async fn Registry::lock_worktrees_file(
  registry : Registry,
  workspace : @pathx.Absolute,
) -> @fsx.FileLock {
  @fsx.FileLock::acquire(registry.worktrees_file(workspace).to_path()) catch {
    error => raise WorktreeError("could not lock the worktree list: \{error}")
  }
}

///|
#derive(Eq)
priv struct WorktreeEntry {
  name : String
  checkout : WorktreeCheckout
  base : String
  provisioning : Bool
  // OpenSeek conversations are the members of `sessions`. An empty list is
  // tolerated for a legacy or hand-edited registry; such a row serves nobody
  // and is cleaned up only by explicit removal.
  sessions : Array[String]
}

///|
/// Persist only concrete owner fields. Registry reads deliberately accept
/// missing owner fields for hand-edited legacy rows, so writing `null` would
/// introduce a second representation for the same ownerless state.
impl ToJson for WorktreeEntry with fn to_json(self) {
  let fields : Map[String, Json] = {
    "name": Json(self.name),
    "base": Json(self.base),
  }
  match self.checkout {
    Branch(branch) => fields["branch"] = Json(branch)
    Detached(recovery_ref) => fields["recovery_ref"] = Json(recovery_ref)
  }
  if !self.sessions.is_empty() {
    fields["sessions"] = Json(self.sessions)
  }
  if self.provisioning {
    fields["provisioning"] = true
  }
  Json(fields)
}

///|
fn Registry::worktrees_file(
  registry : Registry,
  workspace : @pathx.Absolute,
) -> @pathx.Absolute {
  (registry.metadata_dir)(workspace).join(WorktreesFile)
}

///|
fn worktree_dir(workspace : @pathx.Absolute, name : String) -> @pathx.Absolute {
  workspace.join(WorktreesDirName).join(name).normalize()
}

///|
/// One path component and a branch-safe slug: an ASCII letter or digit
/// first, then letters, digits, `.`, `_`, or `-`, at most 64 characters.
/// The leading-alphanumeric rule also excludes `.`, `..`, and a leading `-`
/// (which git would parse as an option).
fn valid_worktree_name(name : String) -> Bool {
  guard name.length() >= 1 && name.length() <= 64 else { return false }
  let mut first = true
  for ch in name {
    let allowed = ch.is_ascii_alphabetic() ||
      ch.is_ascii_digit() ||
      (!first && (ch == '.' || ch == '_' || ch == '-'))
    guard allowed else { return false }
    first = false
  }
  true
}

///|
/// A registry row's optional owner id: present, a JSON string, and non-empty.
/// A blank id names no conversation, so it reads as an unbound row.
fn owner_field(fields : Map[String, Json], key : String) -> String? {
  guard fields.get(key) is Some(String(id)) && !id.is_empty() else {
    return None
  }
  Some(id)
}

///|
/// A registry row's OpenSeek members. Rows written before a worktree could
/// hold more than one conversation name their single member as `session`;
/// that spelling stays readable and is rewritten as `sessions` by the next
/// registry commit. Blank and repeated ids name no further conversation.
fn session_members(fields : Map[String, Json]) -> Array[String] {
  guard fields.get("sessions") is Some(Array(items)) else {
    return match owner_field(fields, "session") {
      Some(id) => [id]
      None => []
    }
  }
  let members : Array[String] = []
  for item in items {
    if item is String(id) && !id.is_empty() && !members.contains(id) {
      members.push(id)
    }
  }
  members
}

///|
/// The registered worktrees of `workspace`, dropping anything malformed: an
/// entry without a valid name, checkout reference, and base string is dropped
/// rather than poisoning every later operation. A missing registry is normal
/// on first use. A failed read must stop placement lookup and any rewrite.
/// Hosts copying bindings into another store need a complete snapshot.
/// Strict reads reject rows that would be lost or bind an owner twice.
async fn Registry::read_worktrees_unlocked(
  registry : Registry,
  workspace : @pathx.Absolute,
  strict~ : Bool = false,
) -> Array[WorktreeEntry] {
  let text = @fsx.read_text_if_exists(
    registry.worktrees_file(workspace).to_path(),
  ) catch {
    @os_error.OsError(_, ..) as error =>
      raise WorktreeError("could not read the worktree list: \{error}")
    error => raise error
  }
  guard text is Some(text) else { return [] }
  let json = @json.parse(text) catch { _ => Json::null() }
  guard json is Object(fields) && fields.get("worktrees") is Some(Array(items)) else {
    if strict {
      raise WorktreeError("invalid worktree registry")
    }
    return []
  }
  let entries : Array[WorktreeEntry] = []
  for item in items {
    guard item is Object(fields) else { continue }
    guard fields.get("name") is Some(String(name)) && valid_worktree_name(name) else {
      continue
    }
    if entries.any(existing => existing.name == name) {
      continue
    }
    let checkout = match (fields.get("branch"), fields.get("recovery_ref")) {
      (Some(String(branch)), None) if !branch.is_empty() => Branch(branch)
      (None, Some(String(recovery_ref))) if valid_recovery_ref(
          name, recovery_ref,
        ) => Detached(recovery_ref)
      _ => continue
    }
    guard fields.get("base") is Some(String(base)) else { continue }
    let sessions = session_members(fields)
    if strict {
      let valid = match (fields.get("sessions"), fields.get("session")) {
        (Some(Array(ids)), None) => sessions.length() == ids.length()
        (None, Some(String(id))) => !id.is_empty()
        (None, None) => true
        _ => false
      }
      guard valid &&
        !entries.any(e => e.sessions.any(id => sessions.contains(id))) else {
        raise WorktreeError("invalid or ambiguous worktree membership")
      }
    }
    let provisioning = fields.get("provisioning") is Some(True)
    entries.push({ name, checkout, base, sessions, provisioning, })
  }
  if strict && entries.length() != items.length() {
    raise WorktreeError("invalid worktree entry")
  }
  entries
}

///|
async fn Registry::write_worktrees(
  registry : Registry,
  workspace : @pathx.Absolute,
  entries : Array[WorktreeEntry],
) -> Unit {
  let store = (registry.metadata_dir)(workspace)
  @fsx.ensure_dir(store.to_path()) catch {
    error => raise WorktreeError("could not create \{store}: \{error}")
  }
  let payload : Json = { "worktrees": Json(entries) }
  // A registry update may remove only one conversation's placement while
  // retaining every unrelated row. The save builds the whole replacement
  // beside the live file and renames it into place: a failed or cancelled
  // write leaves the old registry intact instead of truncating it and
  // orphaning all of those other rows, and a reader in another process never
  // sees a partial list.
  (registry.write_text_atomic)(
    registry.worktrees_file(workspace).to_string(),
    payload.stringify(indent=2),
  ) catch {
    error => raise WorktreeError("could not save the worktree list: \{error}")
  }
}

///|
async fn worktree_infos(
  workspace : @pathx.Absolute,
  entries : Array[WorktreeEntry],
) -> Array[@types.WorktreeInfo] {
  let infos : Array[@types.WorktreeInfo] = []
  for entry in entries {
    guard !entry.provisioning else { continue }
    let path = worktree_dir(workspace, entry.name)
    let present = @fsx.is_dir(path.to_path()) catch { _ => false }
    infos.push({
      name: entry.name,
      branch: entry.checkout.branch(),
      base: entry.base,
      sessions: entry.sessions,
      path: path.resource_path(),
      present,
    })
  }
  infos
}

///|
/// Where a conversation of `workspace` runs, as the registry sees it. The
/// third case is deliberately distinct from the first: the registry row is
/// the conversation's durable placement, so a missing checkout must never
/// silently turn that conversation into a workspace-root one. External
/// deletion and unarchiving a worktree conversation both land there.
priv enum SessionTree {
  /// No binding: the conversation runs in the workspace root.
  WorkspaceRoot
  /// Bound, and the checkout is there.
  BoundTree(@pathx.Absolute)
  /// Bound, but the checkout is gone.
  MissingTree(String)
}

///|
async fn Registry::tree_of(
  registry : Registry,
  workspace : @pathx.Absolute,
  session : String,
  expected? : String,
) -> SessionTree {
  worktree_registry_lock.acquire()
  defer worktree_registry_lock.release()
  for
    entry in registry.read_worktrees_unlocked(
      workspace,
      strict=expected is Some(_),
    ) {
    guard entry.sessions.contains(session) else { continue }
    if expected is Some(id) && id != entry.name {
      return MissingTree(id)
    }
    if entry.provisioning {
      return MissingTree(entry.name)
    }
    let dir = worktree_dir(workspace, entry.name)
    let present = @fsx.is_dir(dir.to_path()) catch { _ => false }
    return if present { BoundTree(dir) } else { MissingTree(entry.name) }
  }
  if expected is Some(id) {
    MissingTree(id)
  } else {
    WorkspaceRoot
  }
}

///|
/// The immutable commit a conversation's worktree was created from.
/// Workspace-root conversations have no desktop-owned task boundary and
/// therefore return `None`; their review surface may derive a branch boundary
/// separately. The registry owns the task fact, so callers never infer a
/// worktree base from mutable branch or remote configuration.
pub async fn Registry::tree_base(
  registry : Registry,
  workspace : @pathx.Absolute,
  session : String,
) -> String? {
  worktree_registry_lock.acquire()
  defer worktree_registry_lock.release()
  for entry in registry.read_worktrees_unlocked(workspace) {
    if entry.sessions.contains(session) {
      return Some(entry.base)
    }
  }
  None
}

///|
/// The directory session-scoped file, terminal, and language operations use.
/// `None` for a missing bound checkout: every tool must refuse that state, not
/// let one surface silently operate in the workspace root while the agent is
/// blocked.
pub async fn Registry::tree_dir(
  registry : Registry,
  workspace : @pathx.Absolute,
  session : String,
) -> @pathx.Absolute? {
  match registry.tree_of(workspace, session) {
    BoundTree(dir) => Some(dir)
    WorkspaceRoot => Some(workspace)
    MissingTree(_) => None
  }
}

///|
/// The run cwd for a conversation of `workspace`: like `session_tree_dir`,
/// except that a binding whose checkout disappeared is an error rather than
/// a silent move into the main checkout. The client turns this refusal into
/// the composer's recovery choices: rebuild the checkout or archive the
/// conversation.
pub async fn Registry::run_dir(
  registry : Registry,
  workspace : @pathx.Absolute,
  session : String,
  expected? : String,
) -> @pathx.Absolute {
  match registry.tree_of(workspace, session, expected?) {
    BoundTree(dir) => dir
    WorkspaceRoot => workspace
    MissingTree(name) => raise WorktreeError(missing_checkout_refusal(name))
  }
}

///|
/// What a conversation is told when its worktree's checkout is gone.
fn missing_checkout_refusal(name : String) -> String {
  "worktree \{name} for this conversation is gone; rebuild it or archive the conversation"
}

///|
/// Find this owner's registry row while `worktree_registry_lock` is held.
async fn Host::binding_unlocked(
  host : Host,
  session : String,
  workspace? : @pathx.Absolute,
) -> @pathx.Absolute? {
  let workspace = match workspace {
    Some(dir) => Some(dir)
    None => (host.workspace_of)(session)
  }
  guard workspace is Some(dir) else { return None }
  for entry in host.registry.read_worktrees_unlocked(dir) {
    if entry.sessions.contains(session) {
      return Some(dir)
    }
  }
  None
}

///|
/// Inspect whether archiving would discard uncommitted, untracked, or ignored
/// checkout files. This preflight changes nothing; the final removal repeats
/// the check after the backend writer has been archived, closing the race
/// between confirmation and deletion.
pub async fn Host::archive_check(
  host : Host,
  session : String,
) -> @types.ArchiveNeedsForceReply? {
  match host.checkout_removal(session) {
    Some({ worktree, dirty_paths, dirty_path_count, }) if dirty_path_count > 0 =>
      Some({ worktree, dirty_paths, dirty_path_count, })
    _ => None
  }
}

///|
/// The checkout this owner would remove, when one is on disk and no other
/// conversation still holds it, with a preview of
/// what removing it would discard: its uncommitted and untracked paths, none
/// for a clean checkout. Read-only, like `archive_check`. `workspace` and
/// `family` are as for `archive_checkout`.
pub async fn Host::checkout_removal(
  host : Host,
  session : String,
  workspace? : @pathx.Absolute,
  family~ : Array[String] = [],
) -> @types.CheckoutRemoval? {
  worktree_registry_lock.acquire()
  defer worktree_registry_lock.release()
  guard host.binding_unlocked(session, workspace?) is Some(workspace) else {
    return None
  }
  let shared = host.registry.lock_worktrees_file(workspace)
  defer shared.release()
  guard host.registry
    .read_worktrees_unlocked(workspace)
    .iter()
    .find_first(entry => entry.sessions.contains(session))
    is Some(entry) else {
    return None
  }
  guard !entry.held_by_another(host, workspace, session, family) else {
    return None
  }
  let target = worktree_dir(workspace, entry.name)
  let present = @fsx.is_dir(target.to_path()) catch { _ => false }
  guard present else { return None }
  let status = @gitx.output(target, [
    "status", "--porcelain=v1", "-z", "--untracked-files=all",
  ])
  let (dirty_paths, dirty_path_count) = archive_dirty_path_preview(status)
  Some({ worktree: entry.name, dirty_paths, dirty_path_count, })
}

///|
/// Whether a conversation other than `leaving` and the records leaving with
/// it (`family`: its side chats and sub-runs, moved in the same operation)
/// still works in this row's checkout: it has a slot in the running pump or a
/// live durable record in `workspace`'s store. An archived member keeps its placement but not the
/// directory, and a member that was bound and never started holds nothing
/// either. A session id names a record only within one store, so a record
/// with a member's id in another attached project is a different
/// conversation and holds nothing here.
///
/// Only a record that is not there says its conversation has left. One that
/// cannot be read — a permission or I/O failure — may belong to a
/// conversation still working here, so the archive is refused rather than
/// allowed to delete the checkout under it.
async fn WorktreeEntry::held_by_another(
  self : WorktreeEntry,
  host : Host,
  workspace : @pathx.Absolute,
  leaving : String,
  family : Array[String],
) -> Bool {
  for bound in self.sessions {
    guard leaving != bound && !family.contains(bound) else { continue }
    if (host.session_is_live)(bound) {
      return true
    }
    if (host.record_exists)(workspace, bound) {
      return true
    }
  }
  false
}

///|
/// Remove the checkout bound to this owner while retaining its registry row.
/// Archiving frees the directory, but the placement and a Git reference keep
/// committed work available for an explicit rebuild. Without `force` a dirty
/// checkout refuses; detached HEAD is pinned before its directory is removed.
/// A checkout another conversation still works in stays exactly as it is —
/// this owner keeps its placement there, so unarchiving returns to it — and
/// goes only with the last conversation that holds it.
/// The caller must first fence its own backend writer (OpenSeek's slot claim).
/// An owner without a worktree is a no-op.
///
/// `workspace` names the one project whose registry may hold the placement.
/// A caller that already selected a store passes it: session ids can repeat
/// across projects, and the owner alone resolves to the first project that
/// holds a record with that id.
///
/// `family` names the records leaving together with this owner — its side
/// chats and sub-runs, moved in the same operation — which hold nothing once
/// it is gone.
pub async fn Host::archive_checkout(
  host : Host,
  session : String,
  force : Bool,
  workspace? : @pathx.Absolute,
  family~ : Array[String] = [],
  on_committed? : (String, Array[@types.WorktreeInfo]) -> Unit,
) -> @types.ArchiveNeedsForceReply? {
  worktree_registry_lock.acquire()
  defer worktree_registry_lock.release()
  guard host.binding_unlocked(session, workspace?) is Some(workspace) else {
    return None
  }
  // Another host adding a fork to this worktree holds this lock from the
  // member's binding until its record exists. Deciding in between would see
  // a member that holds nothing yet and delete the checkout its fork is
  // being made in. The row is read again once the lock is granted: the read
  // that found the project may already be stale.
  let shared = host.registry.lock_worktrees_file(workspace)
  defer shared.release()
  let entries = host.registry.read_worktrees_unlocked(workspace)
  guard entries.iter().find_first(entry => entry.sessions.contains(session))
    is Some(entry) else {
    return None
  }
  guard !entry.held_by_another(host, workspace, session, family) else {
    return None
  }
  let target = worktree_dir(workspace, entry.name)
  let present = @fsx.is_dir(target.to_path()) catch { _ => false }
  if present {
    if !force {
      let status = @gitx.output(target, [
        "status", "--porcelain=v1", "-z", "--untracked-files=all",
      ])
      if !status.is_empty() {
        let (dirty_paths, dirty_path_count) = archive_dirty_path_preview(status)
        return Some({ worktree: entry.name, dirty_paths, dirty_path_count, })
      }
    }
    preserve_worktree_head(workspace, entry)
    delete_worktree_checkout(workspace, entry.name)
  } else {
    // The checkout is already gone; retain its last OpenSeek save point.
    remove_missing_checkout(workspace, entry.name)
  }
  // The checkout changed, not the placement. Publish the retained row with
  // `present: false` so every client blocks this conversation immediately;
  // the same row lets unarchive surface the existing Repair flow later.
  @async.protect_from_cancel(() => {
    if on_committed is Some(on_committed) {
      on_committed(
        workspace.resource_path(),
        worktree_infos(workspace, entries),
      )
    }
  })
  None
}

///|
/// Drop the placements of `sessions` from one project's registry and report
/// the remaining rows, or `None` when the registry already held none of them.
/// A row goes with its last member; a row other conversations are still
/// bound to only loses the departing ones. The registry write is atomic, so
/// a failure leaves every row in place for the caller to roll its own work
/// back against.
///
/// This is what permanent deletion of an archived conversation needs: the
/// checkout itself went away when its last conversation was archived.
/// Removing the placement row leaves the recovery reference intact,
/// preserving commits without an unusable ghost placement.
pub async fn Registry::drop_placements(
  registry : Registry,
  workspace : @pathx.Absolute,
  sessions : Array[String],
) -> Array[@types.WorktreeInfo]? {
  worktree_registry_lock.acquire()
  defer worktree_registry_lock.release()
  let shared = registry.lock_worktrees_file(workspace)
  defer shared.release()
  let entries = registry.read_worktrees_unlocked(workspace)
  let remaining : Array[WorktreeEntry] = []
  let mut changed = false
  for entry in entries {
    let staying = entry.sessions.filter(bound => !sessions.contains(bound))
    if staying.length() == entry.sessions.length() {
      remaining.push(entry)
      continue
    }
    changed = true
    if !staying.is_empty() {
      remaining.push({ ..entry, sessions: staying, })
    }
  }
  guard changed else { return None }
  registry.write_worktrees(workspace, remaining)
  Some(worktree_infos(workspace, remaining))
}

///|
/// Add `session` to the worktree `worktree_of` works in, around the creation
/// of `session`'s durable record: a message edit, which replaces a
/// conversation that works in a worktree, keeps working in that checkout,
/// and an imported conversation joins the worktree it was imported into. A
/// fork the user asked for gets one of its own instead, through
/// `add_session_to_new_worktree`. When `worktree_of` works in the workspace
/// root there is no worktree to join, and only the record is created.
///
/// `create_record` is handed the directory `session` will work in. It is
/// read here, under the same locks as the binding, because a directory
/// resolved any earlier may name a checkout that was removed since — and a
/// record written for it would describe a place the registry no longer has.
/// A worktree whose checkout is gone is refused, as a turn there would be.
///
/// The registry stays held from the binding until `create_record` returns,
/// which is what an archive of `worktree_of` serializes against: it sees
/// either the row before the fork existed, or a member whose record is
/// already live. The binding is committed first so that an interruption
/// leaves at worst a member without a record, which holds nothing. Another
/// host's registry writes wait as well, for as long: a create or removal
/// that slipped between this read and this write would be lost to it.
///
/// When `create_record` does not return — it raised, or the request was
/// cancelled — what says whether the fork exists is its record, not how the
/// call that wrote it ended. `record_exists` is asked, and only a fork that
/// is not there has its binding taken back out: a record left without its
/// placement would work in the workspace root on a history made elsewhere.
/// `on_committed` reports the rows whenever the binding stays.
pub async fn Registry::add_session_to_worktree(
  registry : Registry,
  workspace : @pathx.Absolute,
  session~ : String,
  worktree_of~ : String,
  create_record : async (@pathx.Absolute) -> Unit,
  record_exists~ : async () -> Bool,
  on_committed : (Array[@types.WorktreeInfo]) -> Unit,
) -> Unit {
  worktree_registry_lock.acquire()
  defer worktree_registry_lock.release()
  let shared = registry.lock_worktrees_file(workspace)
  defer shared.release()
  let entries = registry.read_worktrees_unlocked(workspace)
  guard entries.search_by(entry => entry.sessions.contains(worktree_of))
    is Some(index) else {
    create_record(workspace)
    return
  }
  let row = entries[index]
  let checkout = worktree_dir(workspace, row.name)
  let present = @fsx.is_dir(checkout.to_path())
  guard present else { raise WorktreeError(missing_checkout_refusal(row.name)) }
  entries[index] = { ..row, sessions: [..row.sessions, session], }
  registry.write_worktrees(workspace, entries)
  {
    errdefer @async.protect_from_cancel(() => {
      if record_exists() {
        on_committed(worktree_infos(workspace, entries))
      } else {
        entries[index] = row
        registry.write_worktrees(workspace, entries)
      }
    })
    create_record(checkout)
  }
  @async.protect_from_cancel(() => {
    on_committed(worktree_infos(workspace, entries))
  })
}

///|
/// Where a fork made by `add_session_to_new_worktree` works. A fork of a
/// workspace-root conversation works in the same directory as its source. A
/// fork of a worktree conversation works in a new worktree at the source
/// checkout's HEAD; `uncommitted` lists up to `ForkUncommittedListLimit`
/// paths the source checkout had uncommitted changes to, which the new one
/// does not have, and `omitted` counts the rest.
pub enum ForkCheckout {
  WorkspaceRoot(@pathx.Absolute)
  NewWorktree(
    dir~ : @pathx.Absolute,
    uncommitted~ : Array[String],
    omitted~ : Int32,
  )
}

///|
/// The directory the fork works in.
pub fn ForkCheckout::dir(self : ForkCheckout) -> @pathx.Absolute {
  match self {
    WorkspaceRoot(dir) | NewWorktree(dir~, ..) => dir
  }
}

///|
const ForkUncommittedListLimit = 20

///|
/// Create `session`'s durable record in a checkout of its own when
/// `worktree_of` works in a worktree: a fork of a worktree conversation gets
/// a new worktree, detached at the source checkout's HEAD and recording the
/// source's base, so the review of either one still spans the whole task.
/// The source's uncommitted changes are not carried: a fork is cut at a past
/// turn, and no state of the source checkout matches that turn's tool
/// results anyway. They are reported to `create_record` instead, which tells
/// the fork. When `worktree_of` works in the workspace root there is no
/// worktree to copy, and only the record is created, there.
///
/// A source whose checkout is gone is refused, as a turn there would be. The
/// registry stays held from reading the source's row until `create_record`
/// returns, as in `add_session_to_worktree`: another host's registry write in
/// between would be lost to this one.
///
/// The new row is committed before `create_record` runs, and the checkout
/// keeps its provisioning lock until the record exists. When
/// `create_record` does not return, `record_exists` decides, as in
/// `add_session_to_worktree`: a fork that exists keeps its worktree and is
/// reported through `on_committed`; one that does not takes its row,
/// checkout and recovery reference back out.
pub async fn Registry::add_session_to_new_worktree(
  registry : Registry,
  workspace : @pathx.Absolute,
  session~ : String,
  worktree_of~ : String,
  create_record : async (ForkCheckout) -> Unit,
  record_exists~ : async () -> Bool,
  on_committed : (Array[@types.WorktreeInfo]) -> Unit,
  settings~ : async (@pathx.Absolute) -> CheckoutSettings,
) -> Unit {
  worktree_registry_lock.acquire()
  defer worktree_registry_lock.release()
  let shared = registry.lock_worktrees_file(workspace)
  defer shared.release()
  let entries = registry.read_worktrees_unlocked(workspace)
  guard entries.iter().find_first(entry => entry.sessions.contains(worktree_of))
    is Some(source) else {
    create_record(WorkspaceRoot(workspace))
    return
  }
  let source_checkout = worktree_dir(workspace, source.name)
  let present = @fsx.is_dir(source_checkout.to_path())
  guard present else {
    raise WorktreeError(missing_checkout_refusal(source.name))
  }
  let head = @gitx.run(source_checkout, [
    "rev-parse", "--verify", "HEAD^{commit}",
  ])
  let status = @gitx.output(source_checkout, [
    "status", "--porcelain=v1", "-z", "--untracked-files=all",
  ])
  let (uncommitted, count) = archive_dirty_path_preview(
    status,
    limit=ForkUncommittedListLimit,
  )
  let workspace_settings = settings(workspace)
  let name = fresh_worktree_name(workspace, entries)
  guard worktree_salt() is Some(salt) else {
    raise WorktreeError("no OS entropy available to identify a worktree")
  }
  let recovery_ref = "\{WorktreeRecoveryPrefix}\{name}-\{salt}"
  @gitx.exclude_from_git(workspace, WorktreesDirName)
  ignore(
    @gitx.run(workspace, [
      "update-ref",
      recovery_ref,
      head,
      "0".repeat(head.length()),
    ]),
  )
  let entry : WorktreeEntry = {
    name,
    checkout: Detached(recovery_ref),
    base: source.base,
    provisioning: false,
    sessions: [session],
  }
  let lock_reason = "\{entry.lock_prefix()}\{salt}"
  let mut published = false
  {
    errdefer @async.protect_from_cancel(() => {
      if published && record_exists() {
        on_committed(worktree_infos(workspace, entries))
        finish_fork_worktree(workspace, entry)
        return
      }
      if published {
        registry.write_worktrees(
          workspace,
          entries.filter(row => row.name != name),
        )
      }
      rollback_worktree_checkout(workspace, name, lock_reason)
      @gitx.rollback(workspace, ["update-ref", "-d", recovery_ref, head])
    })
    ignore(
      @gitx.run(workspace, [
        "worktree",
        "add",
        "--detach",
        "--lock",
        "--reason",
        lock_reason,
        "\{WorktreesDirName}/\{name}",
        head,
      ]),
    )
    let target = worktree_dir(workspace, name)
    if workspace_settings.checkout_submodules {
      provision_initialized_submodules(
        workspace,
        target,
        workspace_settings.submodule_checkout_timeout_seconds,
      )
    }
    entries.push(entry)
    @async.protect_from_cancel(() => {
      registry.write_worktrees(workspace, entries)
      published = true
    })
    create_record(
      NewWorktree(
        dir=target,
        uncommitted~,
        omitted=count - uncommitted.length(),
      ),
    )
  }
  @async.protect_from_cancel(() => {
    on_committed(worktree_infos(workspace, entries))
    finish_fork_worktree(workspace, entry)
  })
}

///|
/// Release a fork's provisioning lock once its record exists. A failure here
/// leaves a fork that was made, so it is logged rather than raised: an error
/// would invite a retry that makes a second fork.
async fn finish_fork_worktree(
  workspace : @pathx.Absolute,
  entry : WorktreeEntry,
) -> Unit {
  finish_worktree_creation(workspace, entry) catch {
    error =>
      if @xlog.warn() is Some(event) {
        event
        ..write_object_begin()
        ..write_object_field("event", "desktop_fork_worktree_unlock_failed")
        ..write_object_field("worktree", entry.name)
        ..write_object_field("error", error.to_string())
        .write_object_end()
      }
  }
}

///|
/// The tree root an absolute in-workspace `path` belongs to: the registered
/// worktree containing it when one does, otherwise the workspace itself. A
/// `.worktrees` path with no registry entry (a worker slice, say) keeps
/// resolving to the workspace root.
pub async fn Registry::owner_dir(
  registry : Registry,
  workspace : @pathx.Absolute,
  path : @pathx.Absolute,
) -> @pathx.Absolute {
  worktree_registry_lock.acquire()
  defer worktree_registry_lock.release()
  for entry in registry.read_worktrees_unlocked(workspace) {
    let dir = worktree_dir(workspace, entry.name)
    if dir.contains(path) {
      return dir
    }
  }
  workspace
}

///|
const ArchiveDirtyPathPreviewLimit = 8

///|
/// Extract a bounded path preview from `git status --porcelain=v1 -z` while
/// retaining the full row count. In `-z` mode a rename/copy consumes the next
/// NUL field as its source; only the current path is useful in the archive
/// warning. `limit` bounds the preview; a fork notice lists more than the
/// archive warning does.
fn archive_dirty_path_preview(
  status : String,
  limit~ : Int32 = ArchiveDirtyPathPreviewLimit,
) -> (Array[String], Int32) {
  let fields = status.split("\u{0}").collect()
  let paths : Array[String] = []
  let mut count = 0
  let mut index = 0
  while index < fields.length() {
    let record = fields[index]
    if record.length() < 4 {
      index += 1
      continue
    }
    let index_status = record.exact_view(end=1)
    let worktree_status = record.exact_view(start=1, end=2)
    let path = record.exact_view(start=3).to_owned()
    count += 1
    if paths.length() < limit {
      paths.push(path)
    }
    if index_status is ("R" | "C") || worktree_status is ("R" | "C") {
      index += 1
    }
    index += 1
  }
  (paths, count)
}

///|
/// Creating a worktree needs the workspace to be a git repository's MAIN
/// checkout: chaining a worktree off a linked one roots it at a checkout
/// that can itself vanish. A workspace attached before the attach-time
/// linked-worktree guard existed may still be one, so the create path
/// re-checks.
async fn require_main_worktree(dir : @pathx.Absolute) -> Unit {
  guard @gitx.dir_pair(dir) is Some((git_dir, common_dir)) else {
    raise WorktreeError(
      "\{dir} is not a git repository (or git is unavailable)",
    )
  }
  guard git_dir == common_dir else {
    raise WorktreeError(
      "\{dir} is a linked git worktree; create worktrees from the main checkout",
    )
  }
  // A repository SUBDIRECTORY stays attachable as a workspace, but cannot
  // host worktrees: `git worktree add` would drop a full-repository
  // checkout inside it — untracked noise in the main checkout (no `.git`
  // here to write an exclusion into) with a cwd at the checkout's root
  // rather than the attached subdirectory. `--show-prefix` is empty
  // exactly at the toplevel, with no path canonicalization to get wrong.
  match @gitx.probe(dir, ["rev-parse", "--show-prefix"]) {
    Some("") => ()
    Some(_) =>
      raise WorktreeError(
        "\{dir} is a repository subdirectory; attach the repository root to use worktrees",
      )
    None =>
      raise WorktreeError(
        "\{dir} is not a git repository (or git is unavailable)",
      )
  }
}

///|
/// Probe the same repository root used by creation without changing Git
/// state. A new repository needs a first commit before it can be checked out.
pub async fn can_create(dir : @pathx.Absolute) -> Bool {
  require_main_worktree(dir) catch {
    WorktreeError(_) => return false
    error => raise error
  }
  checkout_base(dir) is Some(_)
}

///|
async fn checkout_base(dir : @pathx.Absolute) -> String? {
  guard @gitx.is_work_tree(dir) else { return None }
  @gitx.probe(dir, ["rev-parse", "--verify", "HEAD^{commit}"])
}

///|
/// The worktrees of a registered workspace. Read-only: a worktree whose
/// directory was deleted outside the app reports `present: false` here and
/// is cleaned up by `remove_worktree`, never by listing.
pub async fn Registry::list(
  registry : Registry,
  workspace : @pathx.Absolute,
  strict~ : Bool = false,
) -> @types.WorktreesReply {
  worktree_registry_lock.acquire()
  defer worktree_registry_lock.release()
  {
    worktrees: worktree_infos(
      workspace,
      registry.read_worktrees_unlocked(workspace, strict~),
    ),
  }
}

///|
/// The smallest `wt-N` nobody holds: free in the registry, on disk, and as
/// a retained reference. References survive removal, so the counter moves
/// past history instead of pairing a reused name with an old checkout.
async fn fresh_worktree_name(
  dir : @pathx.Absolute,
  entries : Array[WorktreeEntry],
) -> String {
  for n in 1..<=1000 {
    let name = "wt-\{n}"
    if entries.any(entry => entry.name == name) {
      continue
    }
    let occupied = @fsx.exists(worktree_dir(dir, name).to_path()) catch {
      _ => false
    }
    if occupied {
      continue
    }
    // Salted branches survive removal as `openseek/<name>-<salt>`, and
    // branches minted before salting as the bare `openseek/<name>`, so a
    // name's history is the exact ref plus the prefix match.
    if @gitx.probe(dir, [
        "for-each-ref",
        "--format=%(refname)",
        "refs/heads/\{WorktreeBranchPrefix}\{name}",
        "refs/heads/\{WorktreeBranchPrefix}\{name}-*",
        "\{WorktreeRecoveryPrefix}\{name}-*",
      ])
      is Some(listing) &&
      !listing.is_empty() {
      continue
    }
    return name
  }
  raise WorktreeError("no free worktree name below wt-1000; remove some first")
}

///|
priv enum CheckoutRequest {
  CreateOrRepair(String?)
  Prepare(String)
  Repair(String)
}

///|
/// Create a detached worktree `<workspace>/.worktrees/<name>` at the
/// workspace's current HEAD, with a private recovery reference, bound
/// from birth to `session` — creation IS the binding, so the start path never
/// mutates the registry and a refused start cannot re-route a conversation.
/// The owner id is the idempotency key: an owner that already holds a
/// worktree gets that binding back instead of a second checkout, which is
/// what makes a lost create reply safe to retry. The name is host-generated
/// (`wt-N`); the wire op takes none — `name?` exists for tests, which need
/// deterministic fixtures and keep the holder-naming refusals covered.
/// The whole op runs under `workspace_lifecycle_lock` (like removal), so
/// it serializes with workspace detachment and with binding starts; the
/// registry write and `on_committed` broadcast are one shielded commit,
/// the `add_workspace` pattern, with cancellation rolling the fresh
/// checkout back best-effort (it holds no user data yet).
pub async fn Host::create(
  host : Host,
  workspace : @pathx.Absolute,
  session : String,
  on_committed : (Array[@types.WorktreeInfo]) -> Unit,
  name? : String,
) -> @types.WorktreeCreateReply {
  host.create_inner(workspace, session, on_committed, CreateOrRepair(name))
}

///|
/// Prepare a new binding for a host that publishes sessions separately.
/// Persist a fresh 32-digit lowercase hex attempt ID before calling. After
/// failure, cancel that attempt before retrying, even if the reply was lost.
pub async fn Host::prepare(
  host : Host,
  workspace : @pathx.Absolute,
  session : String,
  attempt : String,
) -> @types.WorktreeCreateReply {
  host.create_inner(workspace, session, _ => (), Prepare(attempt))
}

///|
/// Repair only the named binding. A missing registration must never
/// create a replacement checkout from today's project HEAD.
pub async fn Host::repair(
  host : Host,
  workspace : @pathx.Absolute,
  session : String,
  expected : String,
) -> @types.WorktreeCreateReply {
  host.create_inner(workspace, session, _ => (), Repair(expected))
}

///|
async fn Host::create_inner(
  host : Host,
  workspace : @pathx.Absolute,
  session : String,
  on_committed : (Array[@types.WorktreeInfo]) -> Unit,
  request : CheckoutRequest,
) -> @types.WorktreeCreateReply {
  let explicit : String? = if request is CreateOrRepair(Some(name)) {
    let name = name.trim().to_owned()
    guard valid_worktree_name(name) else {
      raise WorktreeError(
        "worktree names start with a letter or digit and use only letters, digits, '.', '_', and '-' (at most 64 characters)",
      )
    }
    Some(name)
  } else {
    None
  }
  host.lifecycle_lock.acquire()
  defer host.lifecycle_lock.release()
  // Registration is checked under the lifecycle lock, which detachment also
  // holds: a workspace can no longer slip out of the registry between this
  // check and the registry commit below.
  guard (host.registered_dir)(workspace) is Some(dir) else {
    raise WorktreeError("\{workspace} is not a registered workspace")
  }
  require_main_worktree(dir)
  // Verify the lossless metadata format before creating any ref, checkout or
  // registry row. Older Git accepts add but rejects list -z during the final
  // unlock, otherwise leaving a published, provisioning-locked checkout.
  ignore(worktree_listing(dir))
  (host.ensure_not_archived)(session)
  // The claim is taken under this same lifecycle lock, so the operation
  // that holds it either has not started or is not finished.
  guard !(host.session_is_moving)(session) else {
    raise WorktreeError("this conversation is being archived or deleted")
  }
  // Snapshot this workspace's setting once for the lifecycle operation. A
  // concurrent page edit applies to the next create or repair instead of
  // changing this checkout halfway through.
  let workspace_settings = (host.settings)(dir)
  let checkout_submodules = workspace_settings.checkout_submodules
  let submodule_checkout_timeout_seconds = workspace_settings.submodule_checkout_timeout_seconds
  worktree_registry_lock.acquire()
  defer worktree_registry_lock.release()
  // Held across the git work below as well as the registry write: a create
  // that released between them would let another host's create pick the same
  // name after this one probed it as free.
  let shared = host.registry.lock_worktrees_file(dir)
  defer shared.release()
  let entries = host.registry.read_worktrees_unlocked(
    dir,
    strict=!(request is CreateOrRepair(_)),
  )
  // This conversation already holds its environment. Two shapes land here:
  // the idempotent replay of a create whose reply was lost, and the repair
  // of a checkout deleted outside the app. Repair uses the saved
  // reference without adopting external changes to the missing checkout.
  for entry in entries {
    guard entry.sessions.contains(session) else { continue }
    if request is Repair(id) && entry.name != id {
      raise WorktreeError("worktree binding has changed")
    }
    guard !(request is Prepare(_)) && !entry.provisioning else {
      raise WorktreeError(
        "the pending checkout must be recovered before retrying",
      )
    }
    let present = @fsx.is_dir(worktree_dir(dir, entry.name).to_path()) catch {
      _ => false
    }
    if present {
      // A replay can follow a repair cancelled after `git worktree add`
      // restored the checkout but before its notification ran. Republish the
      // complete host-derived list so that retry repairs every client's stale
      // `present: false` view instead of returning success invisibly.
      finish_worktree_creation(dir, entry)
      let infos = worktree_infos(dir, entries)
      @async.protect_from_cancel(() => on_committed(infos))
      return { name: entry.name, worktrees: infos, }
    }
    // The repair: presence is what the clients render, so the restored
    // checkout is a registry commit like any other and broadcasts as one.
    restore_worktree_checkout(
      dir,
      entry,
      checkout_submodules~,
      submodule_checkout_timeout_seconds~,
    )
    let infos = worktree_infos(dir, entries)
    @async.protect_from_cancel(() => on_committed(infos))
    return { name: entry.name, worktrees: infos, }
  }
  if request is Repair(_) {
    raise WorktreeError("worktree binding is missing")
  }
  // The host checks running sessions and durable history before placement.
  if (host.session_is_live)(session) {
    raise WorktreeError(
      "this conversation is already starting; a worktree binds before its first prompt",
    )
  }
  if (host.has_history)(session) {
    raise WorktreeError(
      "this conversation already has history; a worktree binds a new one",
    )
  }
  for path in (host.registered)() {
    guard path.0 != dir.to_string() else { continue }
    for entry in host.registry.read_worktrees_unlocked(path) {
      if entry.sessions.contains(session) {
        raise WorktreeError(
          "this conversation already runs in worktree \{entry.name} of \{path.0}",
        )
      }
    }
  }
  let name = match explicit {
    Some(name) => name
    None => fresh_worktree_name(dir, entries)
  }
  // Refusals name the holder: the registry entry or the directory (a worker
  // slice can own `.worktrees/<name>` without any registry entry). The recovery
  // reference is freshly salted, so nothing can hold it ahead of us.
  if entries.any(entry => entry.name == name) {
    raise WorktreeError("worktree \{name} already exists in this workspace")
  }
  let target = worktree_dir(dir, name)
  let occupied = @fsx.exists(target.to_path()) catch { _ => false }
  if occupied {
    raise WorktreeError(
      "\{target} already exists on disk; another tool may own it",
    )
  }
  // A unique reference keeps archived commits reachable without creating a
  // user branch. Creating it with an expected absent old value is atomic.
  let salt = match request {
    Prepare(token) => token
    _ => {
      guard worktree_salt() is Some(salt) else {
        raise WorktreeError("no OS entropy available to identify a worktree")
      }
      salt
    }
  }
  let recovery_ref = "\{WorktreeRecoveryPrefix}\{name}-\{salt}"
  guard valid_recovery_ref(name, recovery_ref) else {
    raise WorktreeError("invalid worktree preparation ID")
  }
  @gitx.exclude_from_git(dir, WorktreesDirName)
  let base = if request is Prepare(_) {
    guard checkout_base(dir) is Some(commit) else {
      raise WorktreeError("worktree creation requires a checkout with a commit")
    }
    commit
  } else {
    @gitx.run(dir, ["rev-parse", "HEAD"])
  }
  let entry : WorktreeEntry = {
    name,
    checkout: Detached(recovery_ref),
    base,
    provisioning: false,
    sessions: [session],
  }
  if request is Prepare(_) {
    host.registry.write_worktrees(
      dir,
      [..entries, { ..entry, provisioning: true, }],
    )
  }
  ignore(
    @gitx.run(dir, ["update-ref", recovery_ref, base, "0".repeat(base.length())]),
  )
  let lock_reason = "\{entry.lock_prefix()}\{salt}"
  let mut infos : Array[@types.WorktreeInfo] = []
  {
    errdefer @async.protect_from_cancel(() => {
      if !(request is Prepare(_)) {
        rollback_worktree_checkout(dir, name, lock_reason)
        @gitx.rollback(dir, ["update-ref", "-d", recovery_ref, base])
      }
    })
    ignore(
      @gitx.run(dir, [
        "worktree",
        "add",
        "--detach",
        "--lock",
        "--reason",
        lock_reason,
        "\{WorktreesDirName}/\{name}",
        base,
      ]),
    )
    if checkout_submodules {
      provision_initialized_submodules(
        dir, target, submodule_checkout_timeout_seconds,
      )
    }
    entries.push(entry)
    @async.protect_from_cancel(() => {
      // Keep the ownership lock through every fallible preparation step.
      infos = worktree_infos(dir, entries)
      host.registry.write_worktrees(dir, entries)
    })
  }
  // Once the registry is committed, cleanup must never erase the checkout.
  // A retry can finish this unlock if the subprocess fails after publication.
  finish_worktree_creation(dir, entry)
  @async.protect_from_cancel(() => on_committed(infos))
  { name, worktrees: infos, }
}

///|
/// Restore the last saved detached HEAD, or an existing legacy branch.
/// Only this checkout's stale registration is removed; other worktrees and
/// their saved references are unaffected.
async fn restore_worktree_checkout(
  dir : @pathx.Absolute,
  entry : WorktreeEntry,
  checkout_submodules~ : Bool,
  submodule_checkout_timeout_seconds~ : Int32,
) -> Unit {
  let revision = entry.checkout.revision()
  let commit = @gitx.run(dir, ["rev-parse", "--verify", "\{revision}^{commit}"])
  finish_worktree_creation(dir, entry)
  remove_missing_checkout(dir, entry.name)
  guard worktree_salt() is Some(salt) else {
    raise WorktreeError("no OS entropy available to identify a worktree repair")
  }
  let lock_reason = "\{entry.lock_prefix()}\{salt}"
  @gitx.exclude_from_git(dir, WorktreesDirName)
  let target = worktree_dir(dir, entry.name)
  errdefer @async.protect_from_cancel(() => {
    rollback_worktree_checkout(dir, entry.name, lock_reason)
  })
  let args = ["worktree", "add", "--lock", "--reason", lock_reason]
  match entry.checkout {
    Branch(branch) => {
      args.push("\{WorktreesDirName}/\{entry.name}")
      args.push(branch)
    }
    Detached(_) => {
      args.push("--detach")
      args.push("\{WorktreesDirName}/\{entry.name}")
      args.push(commit)
    }
  }
  ignore(@gitx.run(dir, args))
  if checkout_submodules {
    provision_initialized_submodules(
      dir, target, submodule_checkout_timeout_seconds,
    )
  }
  @async.protect_from_cancel(() => {
    ignore(
      @gitx.run(dir, ["worktree", "unlock", "\{WorktreesDirName}/\{entry.name}"]),
    )
  })
}

///|
/// Only a checkout bearing this invocation's random lock token is ours to
/// roll back. A failed add that raced another process cannot remove its tree,
/// even when both checkouts would have had the same detached commit.
async fn rollback_worktree_checkout(
  dir : @pathx.Absolute,
  name : String,
  lock_reason : String,
) -> Unit {
  // Called under a cancellation shield while an earlier error propagates.
  let reason = worktree_lock_reason(dir, name) catch { _ => return }
  if reason == Some(lock_reason) {
    @gitx.rollback(dir, [
      "worktree",
      "remove",
      "--force",
      "--force",
      "\{WorktreesDirName}/\{name}",
    ])
  }
}

///|
/// An external `git worktree lock` must remain authoritative even on the
/// gitlink cleanup path, where Git cannot perform the removal itself.
async fn worktree_lock_reason(dir : @pathx.Absolute, name : String) -> String? {
  guard checkout_states(dir).get(name) is Some(state) else { return None }
  state.lock_reason
}

///|
/// Delete a registered worktree's checkout with `git worktree remove
/// --force` — always forced, because plain `worktree remove` refuses ANY
/// checkout containing a submodule gitlink, initialized or not, even a
/// perfectly clean one. The caller's porcelain dirty check (and its
/// discard-confirmation dialog) is the one cleanliness policy; Git's own
/// would add nothing but the gitlink refusal. Everything else worth
/// enforcing, Git still enforces under a single `--force`: it validates
/// that the path really is this repository's linked worktree (a directory
/// re-occupied by some other repository fails validation and survives),
/// refuses an externally locked worktree (that takes a second `--force`,
/// never passed here), and cleans up the checkout's admin directory —
/// submodule clones under it included, Git's native `--force` semantics.
async fn delete_worktree_checkout(
  workspace : @pathx.Absolute,
  name : String,
) -> Unit {
  ignore(
    @gitx.run(workspace, [
      "worktree",
      "remove",
      "--force",
      "\{WorktreesDirName}/\{name}",
    ]),
  )
}

///|
/// Remove a worktree's checkout and registry entry. Its recovery reference
/// (or legacy branch) survives, retaining committed work. Uncommitted changes
/// are discarded only behind `force`.
/// Every bound conversation is drained first (an idle serve process still
/// has its cwd inside the directory being deleted); each then becomes a
/// plain workspace conversation with its history intact. If its directory was
/// deleted outside the app, only this worktree's Git registration is removed.
pub async fn Host::remove(
  host : Host,
  workspace : @pathx.Absolute,
  name : String,
  force : Bool,
  on_committed : (Array[@types.WorktreeInfo]) -> Unit,
) -> @types.WorktreesReply {
  let name = name.trim().to_owned()
  // The lifecycle lock excludes concurrent creates and workspace
  // detachments for the whole removal — the registration check below runs
  // under it, so a detach that wins the lock cannot leave this op deleting
  // a checkout from an already-detached workspace.
  host.lifecycle_lock.acquire()
  defer host.lifecycle_lock.release()
  guard (host.registered_dir)(workspace) is Some(dir) else {
    raise WorktreeError("\{workspace} is not a registered workspace")
  }
  let entry = {
    worktree_registry_lock.acquire()
    defer worktree_registry_lock.release()
    host.registry
    .read_worktrees_unlocked(dir)
    .iter()
    .find_first(entry => entry.name == name)
  }
  guard entry is Some(entry) else {
    raise WorktreeError("no worktree named \{name} in this workspace")
  }
  (host.drain_sessions)(entry.sessions)
  // Serialize saving and removal with archive and repair.
  worktree_registry_lock.acquire()
  defer worktree_registry_lock.release()
  // Before the deletion, not just before the write: a sidecar this process
  // refuses to open would otherwise fail the removal only once the checkout
  // — and under `force` its uncommitted work — was already gone, leaving the
  // registry row behind.
  let shared = host.registry.lock_worktrees_file(dir)
  defer shared.release()
  // Other hosts can bind another session or replace the named checkout
  // during the drain. Even force applies only to the row we drained.
  let entries = host.registry.read_worktrees_unlocked(dir)
  guard entries.contains(entry) else {
    raise WorktreeError(
      "worktree \{name} changed during removal; refresh the worktree list and retry",
    )
  }
  let target = worktree_dir(dir, name)
  let present = @fsx.is_dir(target.to_path()) catch { _ => false }
  if present {
    if !force {
      let status = @gitx.run(target, ["status", "--porcelain"])
      guard status.is_empty() else {
        raise WorktreeError(
          "worktree \{name} has uncommitted changes; force removal discards them",
        )
      }
    }
    preserve_worktree_head(dir, entry)
    delete_worktree_checkout(dir, name)
  } else {
    // The checkout is already gone; retain its last OpenSeek save point.
    remove_missing_checkout(dir, name)
  }
  let remaining = entries.filter(entry => entry.name != name)
  let mut infos : Array[@types.WorktreeInfo] = []
  @async.protect_from_cancel(() => {
    host.registry.write_worktrees(dir, remaining)
    infos = worktree_infos(dir, remaining)
    on_committed(infos)
  })
  { worktrees: infos, }
}
