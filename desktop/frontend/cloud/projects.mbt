///|
pub(all) enum ProjectChange {
  CreateProject(String)
  RenameProject(@workspace.ProjectId, String)
  DeleteProject(@workspace.ProjectId)
}

///|
pub(all) enum ProjectOutcome {
  Saved(@workspace.Project)
  Removed(@workspace.ProjectId, Array[String])
}

///|
fn ProjectChange::valid_for(self : ProjectChange, state : State) -> Bool {
  match self {
    CreateProject(name) => !name.is_blank()
    RenameProject(id, name) =>
      !name.is_blank() && state.project_name(id) is Some(_)
    DeleteProject(id) => state.project_name(id) is Some(_)
  }
}

///|
fn State::project_sessions(
  self : State,
  id : @workspace.ProjectId,
) -> Array[String] {
  [
    for row in self.sidebar_sessions() if row.location.project_id() == Some(id) => {
      row.id
    }
  ]
}

///|
async fn ProjectChange::send(
  self : ProjectChange,
  token : String,
  state : State,
  request_id : Int32,
) -> Msg {
  let result : Result[ProjectOutcome, Failure] = try {
    match self {
      CreateProject(name) | RenameProject(_, name) => {
        let (method_, path) = match self {
          RenameProject(id, _) =>
            (@http.Patch, "/v1/projects/" + @uri.encode_component(id.0))
          _ => (@http.Post, "/v1/projects")
        }
        let project = decode_project(
          request(cloud_origin, path, method_, token~, body={
            "name": Json(name.trim().to_owned()),
          }),
        )
        if self is RenameProject(id, _) && project.id != id {
          raise @cloud_client.RequestError(Malformed)
        }
        Ok(Saved(project))
      }
      DeleteProject(id) => {
        let sessions = state.project_sessions(id)
        delete_resource(
          token,
          "/v1/projects/\{@uri.encode_component(id.0)}?confirm=true",
        )
        Ok(Removed(id, sessions))
      }
    }
  } catch {
    @cloud_client.RequestError(error) => Err(error)
    _ => Err(Unreachable)
  }
  ProjectReply(state.epoch, request_id, result)
}

///|
fn State::remove_project(
  self : State,
  id : @workspace.ProjectId,
  previous : Array[String],
  token : String?,
) -> (State, @cmd.Cmd) {
  // A concurrent refresh can hide the deleting project or reveal newer chats.
  let sessions = Set::from_array(previous)
  for session in self.project_sessions(id) {
    sessions.insert(session)
  }
  let commands = [
    for session in sessions => self.cache_mutation(token, Remove(session~))
  ]
  let creation = self.creation.filter(draft => {
    draft.destination != ExistingProject(id)
  })
  if creation is None && self.creation is Some(draft) {
    sessions.insert(draft.id)
  }
  let next = self.forget_sessions(sessions.to_array())
  let worktrees = next.worktrees.copy()
  worktrees.remove(id)
  (
    {
      ..next,
      worktrees,
      worktree_requests: next.worktree_requests.filter((_, request) => {
        request.0 != id
      }),
      projects: self.projects.filter(p => p.id != id),
      creation,
      cached_catalog_pending: false,
    },
    @cmd.batch(commands),
  )
}

///|
/// Install the committed project before selecting it, even if a later catalog read fails.
pub fn State::with_project(self : State, project : @workspace.Project) -> State {
  let projects = self.projects.copy()
  match projects.search_by(p => p.id == project.id) {
    Some(index) => projects[index] = project
    None => projects.push(project)
  }
  { ..self, projects, }
}
