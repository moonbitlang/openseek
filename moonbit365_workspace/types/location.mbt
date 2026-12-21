///|
/// An opaque project identifier scoped to one host. The host chooses its
/// spelling, for example a canonical path on Desktop or a UUID in Cloud.
#derive(Debug, Eq, Hash)
pub(all) struct ProjectId(String)

///|
/// An opaque identifier within a project. Desktop uses the registered
/// worktree name.
#derive(Debug, Eq, Hash)
pub(all) struct WorktreeId(String)

///|
/// A project's identity and current display name. Names may repeat.
#derive(Debug, Eq)
pub(all) struct Project {
  id : ProjectId
  name : String
}

///|
/// Where a conversation belongs, independent of checkout availability.
/// Standalone directories are identified by the conversation itself.
#derive(Debug, Eq, Hash)
pub(all) enum Location {
  Standalone
  Project(ProjectId)
  Worktree(ProjectId, WorktreeId)
}

///|
/// The project owning this conversation, including worktree checkouts.
///
/// ```mbt check
/// test {
///   let id = @types.ProjectId("p")
///   let location = @types.Location::Worktree(id, WorktreeId("fix"))
///   assert_eq(location.project_id(), Some(id))
/// }
/// ```
pub fn Location::project_id(self : Location) -> ProjectId? {
  match self {
    Standalone => None
    Project(id) | Worktree(id, _) => Some(id)
  }
}
