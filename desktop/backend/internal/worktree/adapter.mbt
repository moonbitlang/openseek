///|
pub using @core {type WorktreeError, type ForkCheckout}

///|
let registry : @core.Registry = {
  metadata_dir: @workspaces.store_root,
  write_text_atomic: (path, text) => {
    @openseek/atomic_file.write_text_atomic(path, text)
  },
}

///|
async fn settings(
  workspaces : @workspaces.Registry,
  dir : @pathx.Absolute,
) -> @core.CheckoutSettings {
  let settings = workspaces.settings(dir.resource_path())
  {
    checkout_submodules: settings.checkout_submodules,
    submodule_checkout_timeout_seconds: settings.submodule_checkout_timeout_seconds,
  }
}

///|
fn WorktreeHost::core(self : WorktreeHost) -> @core.Host {
  let workspaces = self.workspaces
  {
    registry,
    lifecycle_lock: self.lifecycle_lock,
    registered_dir: dir => workspaces.registered_dir(dir),
    registered: () => workspaces.registered(),
    settings: dir => settings(workspaces, dir),
    workspace_of: session => @session_store.workspace_of(session, workspaces~),
    ensure_not_archived: session => {
      @session_store.ensure_not_archived(session, workspaces~)
    },
    has_history: session => has_history(workspaces, session),
    session_is_live: self.session_is_live,
    session_is_moving: self.session_is_moving,
    record_exists,
    drain_sessions: self.drain_sessions,
  }
}

///|
/// What a worktree lifecycle operation needs from the engine host, which owns
/// none of this package's state and cannot be reached from here.
///
/// `lifecycle_lock` is the host's placement lock — workspace detachment holds
/// it too, so taking it for the whole operation is what keeps a workspace from
/// slipping out of the registry mid-create. `session_is_live` answers whether a
/// conversation already has a slot in the running pump (binding is only for
/// conversations that are new everywhere), and `drain_sessions` closes the
/// engines of conversations whose checkout is about to be deleted — an idle
/// serve process still has its cwd inside that directory. `session_is_moving`
/// answers whether an archive, restore or delete has claimed a conversation's
/// record: such an operation removes the checkout and then settles the
/// placement, and a checkout created or repaired in between would outlive it.
pub(all) struct WorktreeHost {
  workspaces : @workspaces.Registry
  lifecycle_lock : @async.Mutex
  session_is_live : (String) -> Bool
  session_is_moving : (String) -> Bool
  drain_sessions : async (Array[String]) -> Unit
}

///|
/// The durable conversation identity that owns one Desktop worktree.
#derive(Debug, Eq)
enum WorktreeOwner {
  OpenSeekSession(String)
}

///|
pub fn WorktreeOwner::openseek(session : String) -> WorktreeOwner {
  OpenSeekSession(session.trim().to_owned())
}

///|
fn WorktreeOwner::id(self : WorktreeOwner) -> String {
  match self {
    OpenSeekSession(id) => id
  }
}

///|
async fn record_exists(workspace : @pathx.Absolute, bound : String) -> Bool {
  guard @session_store.safe_session_id(bound) else { return false }
  let records = @workspaces.store_root(workspace).join("sessions")
  let record : @fs.FileKind? = Some(@fs.kind(records.join(bound).to_string())) catch {
    @os_error.OsError(NotFound, ..) => None
    error =>
      raise @core.WorktreeError(
        "could not tell whether conversation \{bound} still uses this worktree: \{error}",
      )
  }
  record is Some(Directory)
}

///|
async fn has_history(
  workspaces : @workspaces.Registry,
  session : String,
) -> Bool {
  let global_record : @pathx.Absolute? = workspaces
    .global_store_root()
    .map(root => root.join("sessions").join(session))
  if @session_store.workspace_of(session, workspaces~) is Some(_) {
    true
  } else if global_record is Some(record) {
    @fsx.is_dir(record.to_path()) catch {
      _ => false
    }
  } else {
    false
  }
}

///|
pub async fn WorktreeOwner::archive_check(
  self : WorktreeOwner,
  host : WorktreeHost,
) -> @protocol.ArchiveNeedsForceReply? {
  host.core().archive_check(self.id())
}

///|
pub async fn WorktreeOwner::checkout_removal(
  self : WorktreeOwner,
  host : WorktreeHost,
  workspace? : @pathx.Absolute,
  family~ : Array[String] = [],
) -> @protocol.CheckoutRemoval? {
  host.core().checkout_removal(self.id(), workspace?, family~)
}

///|
pub async fn WorktreeOwner::archive_checkout(
  self : WorktreeOwner,
  host : WorktreeHost,
  force : Bool,
  workspace? : @pathx.Absolute,
  family~ : Array[String] = [],
  on_committed? : (String, Array[@protocol.WorktreeInfo]) -> Unit,
) -> @protocol.ArchiveNeedsForceReply? {
  host
  .core()
  .archive_checkout(self.id(), force, workspace?, family~, on_committed?)
}

///|
pub async fn drop_placements(
  workspace : @pathx.Absolute,
  sessions : Array[String],
) -> Array[@protocol.WorktreeInfo]? {
  registry.drop_placements(workspace, sessions)
}

///|
pub async fn add_session_to_worktree(
  workspace : @pathx.Absolute,
  session~ : String,
  worktree_of~ : String,
  create_record : async (@pathx.Absolute) -> Unit,
  record_exists~ : async () -> Bool,
  on_committed : (Array[@protocol.WorktreeInfo]) -> Unit,
) -> Unit {
  registry.add_session_to_worktree(
    workspace,
    session~,
    worktree_of~,
    create_record,
    record_exists~,
    on_committed,
  )
}

///|
pub async fn add_session_to_new_worktree(
  workspace : @pathx.Absolute,
  session~ : String,
  worktree_of~ : String,
  create_record : async (ForkCheckout) -> Unit,
  record_exists~ : async () -> Bool,
  on_committed : (Array[@protocol.WorktreeInfo]) -> Unit,
  workspaces~ : @workspaces.Registry,
) -> Unit {
  registry.add_session_to_new_worktree(
    workspace,
    session~,
    worktree_of~,
    create_record,
    record_exists~,
    on_committed,
    settings=dir => settings(workspaces, dir),
  )
}

///|
pub async fn list(
  workspace : @pathx.Absolute,
  workspaces~ : @workspaces.Registry,
) -> @protocol.WorktreesReply {
  guard workspaces.registered_dir(workspace) is Some(dir) else {
    raise @core.WorktreeError("\{workspace} is not a registered workspace")
  }
  registry.list(dir)
}

///|
pub async fn create(
  host : WorktreeHost,
  workspace : @pathx.Absolute,
  owner : WorktreeOwner,
  on_committed : (Array[@protocol.WorktreeInfo]) -> Unit,
  name? : String,
) -> @protocol.WorktreeCreateReply {
  let owner_id = owner.id()
  guard @session_store.safe_session_id(owner_id) else {
    raise @core.WorktreeError(
      "a worktree binds to a conversation; session id invalid",
    )
  }
  host.core().create(workspace, owner_id, on_committed, name?)
}

///|
pub async fn remove(
  host : WorktreeHost,
  workspace : @pathx.Absolute,
  name : String,
  force : Bool,
  on_committed : (Array[@protocol.WorktreeInfo]) -> Unit,
) -> @protocol.WorktreesReply {
  host.core().remove(workspace, name, force, on_committed)
}

///|
pub async fn tree_base(
  workspace : @pathx.Absolute,
  session : String,
) -> String? {
  registry.tree_base(workspace, session)
}

///|
pub async fn tree_dir(
  workspace : @pathx.Absolute,
  session : String,
) -> @pathx.Absolute? {
  registry.tree_dir(workspace, session)
}

///|
pub async fn run_dir(
  workspace : @pathx.Absolute,
  session : String,
) -> @pathx.Absolute {
  registry.run_dir(workspace, session)
}

///|
pub async fn owner_dir(
  workspace : @pathx.Absolute,
  path : @pathx.Absolute,
) -> @pathx.Absolute {
  registry.owner_dir(workspace, path)
}
