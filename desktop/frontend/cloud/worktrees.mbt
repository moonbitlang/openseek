///|
#derive(Eq)
pub enum WorktreeChoice {
  Unavailable
  Checking(Int32)
  ProjectRoot
  NewWorktree
}

///|
pub fn State::draft_worktree_mode(self : State) -> Bool? {
  match self.creation {
    Some({ worktree: ProjectRoot, .. }) => Some(false)
    Some({ worktree: NewWorktree, .. }) => Some(true)
    _ => None
  }
}

///|
/// Only the selected project needs a Git probe. A new selection supersedes
/// even a late response for the same project after switching away and back.
fn State::select_destination(
  self : State,
  creation : Creation,
  token : String?,
  emit : @cmd.Emit[Msg],
) -> (State, @cmd.Cmd, String?) {
  let state = { ..self, creation: Some(creation), notice: None, }
  guard creation.destination is ExistingProject(project) &&
    token is Some(token) &&
    creation.worktree is Unavailable else {
    return (state, @cmd.none, None)
  }
  let probe = state.sequence + 1
  let command = run(emit, () => {
    let result = try {
      let path = "/v1/projects/" +
        @uri.encode_component(project.0) +
        "/worktrees"
      Ok(required_bool(request(cloud_origin, path, Get, token~), "can_create"))
    } catch {
      @cloud_client.RequestError(error) => Err(error)
      _ => Err(Unreachable)
    }
    WorktreeAvailability(state.epoch, probe, result)
  })
  (
    {
      ..state,
      sequence: probe,
      creation: Some({ ..creation, worktree: Checking(probe), }),
    },
    command,
    None,
  )
}
