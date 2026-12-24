///|
/// UI ownership is independent of the host transport. Cloud conversations
/// have an account and session, but no device or local filesystem host.
#derive(Eq, Hash, Debug)
pub(all) enum ConversationIdentity {
  Host(ConversationKey)
  Cloud(account~ : String, session~ : String)
}

///|
pub fn ConversationIdentity::host(
  self : ConversationIdentity,
) -> ConversationKey? {
  match self {
    Host(key) => Some(key)
    Cloud(..) => None
  }
}

///|
pub fn ConversationIdentity::session(self : ConversationIdentity) -> String {
  match self {
    Host(key) => key.session
    Cloud(session~, ..) => session
  }
}

///|
pub fn ConversationIdentity::key(self : ConversationIdentity) -> String {
  match self {
    Host(key) => "host:\{key.channel.uri_authority()}:\{key.session}"
    Cloud(account~, session~) =>
      "cloud:\{account.length()}:\{account}:\{session}"
  }
}

///|
/// The host or account scopes all IDs. A catalog may know a project before
/// it knows the checkout (an old cache or a newly allocated worktree).
/// Availability of the directory never changes this binding.
#derive(Debug, Eq)
pub(all) enum SessionLocation {
  Known(@workspace.Location)
  Unresolved(@workspace.ProjectId?)
}

///|
pub fn SessionLocation::project_id(
  self : SessionLocation,
) -> @workspace.ProjectId? {
  match self {
    Known(location) => location.project_id()
    Unresolved(id) => id
  }
}

///|
pub fn SessionLocation::is_independent(self : SessionLocation) -> Bool {
  self is Known(Standalone)
}

///|
pub fn SessionLocation::worktree_name(self : SessionLocation) -> String? {
  match self {
    Known(Worktree(_, id)) => Some(id.0)
    _ => None
  }
}

///|
/// This is a display label only. Renaming and exporting use the original title.
pub fn SessionLocation::label(self : SessionLocation, title : String) -> String {
  match self.worktree_name() {
    None => title
    Some(name) => title + " · " + name
  }
}

///|
/// The target of a new conversation, before a checkout is allocated.
#derive(Eq)
pub(all) enum Destination {
  Independent
  ExistingProject(@workspace.ProjectId)
  ImportGithub(String, String)
}

///|
/// Starting another chat inherits the project, never a particular worktree.
/// The host chooses its default checkout policy for the new draft.
pub fn SessionLocation::destination(self : SessionLocation) -> Destination? {
  match self.project_id() {
    Some(id) => Some(ExistingProject(id))
    None if self.is_independent() => Some(Independent)
    None => None
  }
}

///|
/// A worktree request has no assigned name until the registry confirms it.
pub fn Destination::initial_location(
  self : Destination,
  fresh~ : Bool = false,
) -> SessionLocation {
  match self {
    Independent => Known(Standalone)
    ExistingProject(id) if fresh => Unresolved(Some(id))
    ExistingProject(id) => Known(Project(id))
    ImportGithub(_, _) => Unresolved(None)
  }
}
