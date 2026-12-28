///|
priv struct WorktreeAvailabilityReply {
  can_create : Bool
}

///|
impl FromJson for WorktreeAvailabilityReply with fn from_json(json, path) {
  guard json is { "can_create": flag, .. } else {
    raise @json.JsonDecodeError((path, "expected worktree availability"))
  }
  { can_create: @json.from_json(flag, path=path.add_key("can_create")), }
}

///|
fn State::draft_worktree_control(
  self : State,
  c : Creation,
) -> @composer.WorktreeControl? {
  @composer.WorktreeControl::resolve(
    c.destination.initial_location(),
    empty=true,
    draft=c.worktree,
    busy=self.creating_session(),
  )
}

///|
pub fn State::draft_worktree_mode(self : State) -> Bool? {
  guard self.creation is Some(c) else { return None }
  self
  .draft_worktree_control(c)
  .bind(control => control.draft_mode(c.availability))
}

///|
pub fn State::can_launch(self : State, id : String) -> Bool {
  guard self.creation is Some(c) && c.id == id else { return true }
  c.worktree.can_launch(c.availability)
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
  guard creation.destination is ExistingProject(project) && token is Some(token) else {
    return (state, @cmd.none, None)
  }
  let probe = state.sequence + 1
  let command = run(emit, () => {
    let result = try {
      let path = "/v1/projects/" +
        @uri.encode_component(project.0) +
        "/worktrees"
      let reply : WorktreeAvailabilityReply = @json.from_json(
        request(cloud_origin, path, Get, token~),
      )
      Ok(reply.can_create)
    } catch {
      @json.JsonDecodeError(_) => Err(@cloud_client.Malformed)
      @cloud_client.RequestError(error) => Err(error)
      _ => Err(Unreachable)
    }
    WorktreeAvailability(state.epoch, probe, result)
  })
  (
    {
      ..state,
      sequence: probe,
      creation: Some({ ..creation, availability: Checking(probe), }),
    },
    command,
    None,
  )
}
