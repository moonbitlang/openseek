///|
/// A session run by another program's agent (over ACP) names that agent
/// beside its transcript. The agent keeps the conversation's own context, so
/// the transcript alone cannot continue it, and no other engine may append.
let agent_file_name : String = "agent.json"

///|
/// Which external agent owns a session, and that agent's id for it.
#derive(Eq, Debug)
pub(all) struct SessionAgent {
  agent : String
  agent_session : String
}

///|
fn parse_session_agent(text : String) -> SessionAgent raise {
  guard @json.parse(text)
    is { "agent": String(agent), "agent_session": String(agent_session), .. } &&
    !agent.is_blank() &&
    !agent_session.is_blank() else {
    fail("session agent must name an agent and its session")
  }
  { agent, agent_session, }
}

///|
fn SessionStore::agent_path(
  self : SessionStore,
  id : @agent_session.SessionId,
) -> String raise {
  "\{self.session_dir(id)}/\{agent_file_name}"
}

///|
/// The external agent that owns the session, or `None` for a session
/// openseek runs itself. A file that is present but malformed raises: taking
/// it for absence would let the wrong engine continue the session.
pub async fn SessionStore::agent(
  self : SessionStore,
  id : @agent_session.SessionId,
) -> SessionAgent? {
  let text = @fs.read_text(self.agent_path(id)) catch {
    @os_error.OsError(NotFound, ..) => return None
    error => raise error
  }
  Some(parse_session_agent(text))
}

///|
/// Record the external agent that owns the session. Written before the
/// session's first event, so no transcript ever exists without its owner.
///
/// Raises when the session already has an owner or a transcript: of two
/// processes starting the same session, only one may bind it.
pub async fn SessionStore::save_agent(
  self : SessionStore,
  id : @agent_session.SessionId,
  agent : SessionAgent,
) -> Unit {
  ensure_session_dir(self, id)
  with_session_lock(self, id, Exclusive, () => {
    guard self.agent(id) is None && !@fs.exists(self.session_file_path(id)) else {
      fail("session \{id.value()} was already started by another engine")
    }
    write_text_atomic(
      self.agent_path(id),
      Json::object({
        "agent": Json(agent.agent),
        "agent_session": Json(agent.agent_session),
      }).stringify(),
      dirs=self.session_dir_chain(id),
    )
  })
}

///|
/// Refuse a session an external agent owns, for a caller about to continue
/// or rewrite it with openseek's own engine.
pub async fn SessionStore::require_native(
  self : SessionStore,
  id : @agent_session.SessionId,
) -> Unit {
  if self.agent(id) is Some(owner) {
    fail("session \{id.value()} belongs to \{owner.agent}; continue it there")
  }
}
