///|
/// One binding in a project registry. Only a device can translate a host
/// path into an editor URI. Cloud resources are addressed by session.
#derive(Eq)
pub(all) struct WorktreeRow {
  name : String
  sessions : Array[String]
  path : @common.Uri?
  present : Bool
}

///|
#derive(Eq)
pub(all) struct WorkspaceWorktrees {
  rows : Array[WorktreeRow]
  generation : Int32
}

///|
pub fn WorkspaceWorktrees::binding(
  self : WorkspaceWorktrees,
  session : String,
  location : SessionLocation,
) -> WorktreeRow? {
  guard self.row(session) is Some(row) else { return None }
  match location {
    Known(Worktree(_, name)) if name.0 == row.name => Some(row)
    // Creation has returned the project, but the catalog may still be loading.
    Unresolved(Some(_)) => Some(row)
    _ => None
  }
}

///|
pub fn worktree_rows(
  infos : Array[@protocol.WorktreeInfo],
  resolve~ : (String) -> @common.Uri? = _ => None,
) -> Array[WorktreeRow] {
  [
    for info in infos if !info.name.is_empty() => {
      {
        name: info.name,
        sessions: info.sessions.filter(id => !id.is_empty()),
        path: resolve(info.path),
        present: info.present,
      }
    }
  ]
}

///|
/// Absence of a binding is different from a binding whose checkout is gone.
pub fn WorkspaceWorktrees::row(
  self : WorkspaceWorktrees,
  session : String,
) -> WorktreeRow? {
  self.rows.iter().find_first(row => row.sessions.contains(session))
}

///|
/// Confirm(None) permits deleting the conversation alone. Only the checkout
/// shown in the confirmation can authorize removal of a directory.
#derive(Eq)
pub(all) enum SessionDeletion {
  Preview
  Confirm(@protocol.CheckoutRemoval?)
}

///|
pub fn discard_changes(checkout : @protocol.CheckoutRemoval) -> Bool {
  checkout.dirty_path_count > 0
}
