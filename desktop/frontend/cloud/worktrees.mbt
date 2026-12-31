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
  guard self.creation is Some(c) && c.id == id else {
    return self.checkout_ready(id)
  }
  c.worktree.can_launch(c.availability)
}

///|
#derive(Eq)
pub enum WorktreeRequest {
  List(String, blocking~ : Bool)
  Restore(String, String)
}

///|
fn State::location(self : State, id : String) -> @interop.SessionLocation {
  self.sessions
  .iter()
  .find_first(item => item.id == id)
  .map_or(Unresolved(None), item => item.location)
}

///|
fn State::checkout_project(self : State, id : String) -> @workspace.ProjectId? {
  match self.location(id) {
    Known(Worktree(project, _)) | Unresolved(Some(project)) => Some(project)
    _ => None
  }
}

///|
fn State::binding(self : State, id : String) -> @interop.WorktreeRow? {
  let location = self.location(id)
  location
  .project_id()
  .bind(p => self.worktrees.get(p))
  .bind(r => r.binding(id, location))
}

///|
pub fn State::bound_worktree(self : State, id : String) -> String? {
  match self.location(id) {
    Unresolved(Some(_)) => self.binding(id).map(row => row.name)
    location => location.worktree_name()
  }
}

///|
fn State::repairing(self : State, id : String) -> Bool {
  self.checkout_project(id) is Some(project) &&
  self.bound_worktree(id) is Some(name) &&
  self.worktree_requests
  .values()
  .any(r => r is (p, Restore(_, n)) && p == project && n == name)
}

///|
fn State::checking(self : State, id : String) -> Bool {
  self.worktree_requests
  .values()
  .any(r => r is (_, List(session, blocking=true)) && session == id)
}

///|
pub fn State::workspace_version(self : State, id : String) -> Int32? {
  match self.location(id) {
    Known(Standalone | Project(_)) => Some(0)
    _ if self.binding(id) is Some({ present: true, .. }) &&
      !self.checking(id) &&
      !self.repairing(id) =>
      Some(self.conversations.get(id).map_or(0, c => c.checkout_version))
    _ => None
  }
}

///|
pub fn State::checkout_ready(self : State, id : String) -> Bool {
  self.workspace_version(id) is Some(_)
}

///|
pub fn State::checkout_missing(self : State, id : String) -> Bool {
  self.binding(id) is Some({ present: false, .. })
}

///|
async fn project_worktrees(
  token : String,
  project : @workspace.ProjectId,
) -> Json {
  request(
    cloud_origin,
    "/v1/projects/\{@uri.encode_component(project.0)}/worktrees",
    Get,
    token~,
  )
}

///|
/// A 304 can still hide a checkout removed by another client.
fn State::refresh_checkout(
  self : State,
  visible : String?,
  token : String?,
  emit : @cmd.Emit[Msg],
  command : @cmd.Cmd,
) -> (State, @cmd.Cmd, PageAction?) {
  guard visible is Some(id) else { return (self, command, None) }
  let (next, check) = self.load_checkout(id, token, emit, reason=Refresh)
  (next, @cmd.batch([command, check]), None)
}

///|
priv enum CheckoutReason {
  OpenSession
  Refresh
  Refused
  Repair
}

///|
fn State::load_checkout(
  self : State,
  id : String,
  token : String?,
  emit : @cmd.Emit[Msg],
  reason~ : CheckoutReason = OpenSession,
) -> (State, @cmd.Cmd) {
  guard token is Some(token) &&
    !self.retired.contains(id) &&
    !self.is_archived(id) &&
    self.checkout_project(id) is Some(project) &&
    !self.repairing(id) else {
    return (self, @cmd.none)
  }
  let seq = self.sequence + 1
  let requests = self.worktree_requests.copy()
  let operation = if reason is Repair {
    guard self.session_idle(id) &&
      self.binding(id) is Some({ present: false, name, .. }) else {
      return (self, @cmd.none)
    }
    Restore(id, name)
  } else {
    for key, request in self.worktree_requests {
      if request is (p, List(session, blocking~)) &&
        p == project &&
        session == id {
        if reason is Refresh || (blocking && reason is OpenSession) {
          return (self, @cmd.none)
        }
        requests.remove(key)
      }
    }
    List(id, blocking=!(reason is Refresh && self.checkout_ready(id)))
  }
  let state = if reason is Refused && self.binding(id) is Some(row) {
    // The server just refused this directory. Revoke every member until
    // a list newer than the refusal verifies the binding.
    let worktrees = self.worktrees.copy()
    let rows = worktrees[project].rows.filter(r => r.name != row.name)
    worktrees[project] = { rows, generation: seq, }
    { ..self, worktrees, }
  } else {
    self
  }
  requests[seq] = (project, operation)
  let command = run(emit, () => {
    let result = try {
      let trees = if operation is Restore(_, name) {
        let reply : @protocol.WorktreeCreateReply = @json.from_json(
          request(
            cloud_origin,
            "/v1/sessions/\{@uri.encode_component(id)}/worktree",
            Post,
            token~,
          ),
        )
        guard name == reply.name else {
          raise @cloud_client.RequestError(Malformed)
        }
        reply.worktrees
      } else {
        let reply : @protocol.WorktreesReply = @json.from_json(
          project_worktrees(token, project),
        )
        reply.worktrees
      }
      Ok(@interop.worktree_rows(trees))
    } catch {
      @json.JsonDecodeError(_) => Err(@cloud_client.Malformed)
      @cloud_client.RequestError(error) => Err(error)
      _ => Err(Unreachable)
    }
    CheckoutLoaded(self.epoch, seq, result)
  })
  ({ ..state, worktree_requests: requests, sequence: seq, }, command)
}

///|
fn State::checkout_loaded(
  self : State,
  epoch : Int32,
  seq : Int32,
  result : Result[Array[@interop.WorktreeRow], Failure],
  token : String?,
  emit : @cmd.Emit[Msg],
) -> (State, @cmd.Cmd) {
  guard epoch == self.epoch &&
    self.worktree_requests.get(seq) is Some((project, operation)) else {
    return (self, @cmd.none)
  }
  let requests = self.worktree_requests.copy()
  requests.remove(seq)
  let id = match operation {
    List(id, ..) | Restore(id, _) => id
  }
  let previous = self.worktrees
    .get(project)
    .unwrap_or({ rows: [], generation: -1, })
  let next = { ..self, worktree_requests: requests, }
  guard self.checkout_project(id) == Some(project) && !self.retired.contains(id) else {
    return (next, @cmd.none)
  }
  // A repair or refusal can overtake a list for a different worktree.
  // Never apply that snapshot to the project, even when it is an error.
  if operation is List(_, blocking~) && seq < previous.generation {
    return next.load_checkout(
      id,
      token,
      emit,
      reason=if blocking { OpenSession } else { Refresh },
    )
  }
  let generation = if operation is List(_, ..) {
    seq
  } else {
    self.sequence + 1
  }
  let reply = result
    .to_option()
    .map(rows => ({ rows, generation, } : @interop.WorkspaceWorktrees))
  let binding = reply.bind(r => r.binding(id, self.location(id)))
  let worktrees = self.worktrees.copy()
  let state = { ..next, worktrees, sequence: self.sequence.max(generation), }
  match (operation, binding) {
    (List(_, ..), Some(_)) => {
      worktrees[project] = reply.unwrap()
      for key, pending in self.worktree_requests {
        if key < seq && pending is (p, List(_, ..)) && p == project {
          requests.remove(key)
        }
      }
    }
    (Restore(_, expected), Some({ present: true, name, .. })) if name ==
      expected &&
      previous.row(id) is Some(bound) &&
      bound.name == name => {
      // A POST verifies a single directory. Its other rows may be older
      // than a concurrent list or repair of another checkout.
      worktrees[project] = {
        generation,
        rows: previous.rows.map(r => {
          if r.name == name {
            { ..r, present: true, }
          } else {
            r
          }
        }),
      }
      for key, pending in self.worktree_requests {
        if pending is (p, List(session, ..)) &&
          p == project &&
          bound.sessions.contains(session) {
          requests.remove(key)
        }
      }
    }
    _ => {
      if operation is List(_, ..) && !self.checkout_missing(id) {
        worktrees[project] = {
          ..previous,
          rows: previous.rows.map(r => {
            ..r,
            sessions: r.sessions.filter(s => s != id),
          }),
        }
      }
      let failure : Failure = if result is Err(Unauthorized) {
        Unauthorized
      } else {
        WorktreeUnavailable
      }
      return state.failed(failure)
    }
  }
  if state.notice is Some(Failure(WorktreeUnavailable)) {
    return ({ ..state, notice: None, }, @cmd.none)
  }
  (state, @cmd.none)
}

///|
/// Only the selected project needs a Git probe. A new selection supersedes
/// even a late response for the same project after switching away and back.
fn State::select_destination(
  self : State,
  creation : Creation,
  token : String?,
  emit : @cmd.Emit[Msg],
) -> (State, @cmd.Cmd, PageAction?) {
  let state = { ..self, creation: Some(creation), notice: None, }
  guard creation.destination is ExistingProject(project) && token is Some(token) else {
    return (state, @cmd.none, None)
  }
  let probe = state.sequence + 1
  let command = run(emit, () => {
    let result = try {
      let reply : WorktreeAvailabilityReply = @json.from_json(
        project_worktrees(token, project),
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
