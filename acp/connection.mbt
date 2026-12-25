// An ACP client bound to one agent process: it launches the agent, performs
// the handshake, and drives sessions and prompt turns over newline-delimited
// JSON-RPC on the agent's stdin and stdout.

///|
/// JSON-RPC over a child's pipes, one message per line. A stdout line that is
/// not JSON is skipped, so an agent that prints a stray banner stays usable.
priv struct Pipes {
  reader : &@io.TextReader
  writer : &@io.TextWriter
}

///|
impl @jsonrpc.Transport for Pipes with fn send(self, message) {
  self.writer.write("\{message.stringify()}\n")
}

///|
impl @jsonrpc.Transport for Pipes with fn recv(self) {
  while self.reader.read_until("\n") is Some(line) {
    if line.is_blank() {
      continue
    }
    return Some(@json.parse(line)) catch { _ => continue }
  }
  None
}

///|
/// Time an agent gets for each request that sets up a conversation. The
/// first launch of an agent may unpack or update itself, so this is generous.
const SetupTimeoutMs : Int32 = 60000

///|
/// Time an agent gets to exit by itself once its stdin closes.
const ExitGraceMs : Int32 = 5000

///|
/// Peer messages held while the handler is busy. The reader waits when it is
/// full, which slows the agent down rather than losing an update.
const InboundCapacity : Int32 = 256

///|
/// ACP's code for a request that needs the user to sign in first.
const AuthRequiredCode : Int32 = -32000

///|
/// Why the agent could not do what was asked.
pub(all) suberror AgentError {
  /// The agent has no usable sign-in.
  AuthRequired(String)
  /// The agent answered with an error.
  Refused(String)
  /// The agent's command could not be started.
  NotInstalled(String)
  /// The agent process ended, or never spoke ACP.
  Gone(String)
}

///|
pub impl Show for AgentError with fn output(self, logger) {
  match self {
    AuthRequired(message) => logger.write_string("sign-in required: \{message}")
    NotInstalled(message) => logger.write_string(message)
    Refused(message) => logger.write_string(message)
    Gone(message) => logger.write_string(message)
  }
}

///|
/// What the agent said it can do.
#derive(Eq, Debug)
pub struct Capabilities {
  can_resume : Bool
  can_load : Bool
  images : Bool
}

///|
fn Capabilities::parse(value : Json) -> Capabilities {
  let agent = match value {
    { "agentCapabilities": agent, .. } => agent
    _ => Json::empty_object()
  }
  {
    can_resume: agent
    is { "sessionCapabilities": { "resume": Object(_), .. }, .. },
    can_load: agent is { "loadSession": True, .. },
    images: agent is { "promptCapabilities": { "image": True, .. }, .. },
  }
}

///|
/// The user's answer to a permission question. `Withdrawn` is for a question
/// whose turn was cancelled before anyone answered.
#derive(Eq, Debug)
pub(all) enum PermissionAnswer {
  AllowOnce
  RejectOnce
  Withdrawn
}

///|
/// A session the agent opened, with the modes it offers.
#derive(Eq, Debug)
pub struct AgentSession {
  id : String
  modes : Array[String]
}

///|
/// One piece of a prompt.
#derive(Eq, Debug)
pub(all) enum PromptBlock {
  Text(String)
  Image(media_type~ : String, base64~ : String)
}

///|
fn PromptBlock::wire(self : PromptBlock) -> Json {
  match self {
    Text(text) => { "type": "text", "text": text }
    Image(media_type~, base64~) =>
      { "type": "image", "mimeType": media_type, "data": base64 }
  }
}

///|
/// A running agent that completed the ACP handshake.
struct Connection {
  client : @jsonrpc.Client
  mut capabilities : Capabilities
  // Peer messages the handler has finished with, compared against the
  // client's `inbound_count` to know a turn's updates are all applied.
  mut handled : Int64
  // Set once no further message will be handled.
  mut drained : Bool
  // Owns the agent's pipes and its exit.
  mut runner : @async.Task[Unit]?
  progress : @async.Cond
}

///|
/// Launch `command args...` in `cwd` and complete the ACP handshake. `env` is
/// the agent's whole environment: nothing is inherited, so the caller decides
/// which of its own secrets the agent sees.
///
/// `on_update` runs once per `session/update`, in the order the agent sent
/// them and never two at a time. `on_permission` runs on its own task, so an
/// unanswered question holds up neither updates nor cancellation. The agent's
/// stderr is this process's stderr.
pub async fn connect(
  group : @async.TaskGroup,
  command~ : String,
  args~ : Array[String],
  cwd~ : String,
  env~ : Map[String, String],
  client_version~ : String,
  on_update~ : async (String, Update) -> Unit,
  on_permission~ : async (String, PermissionAsk) -> PermissionAnswer,
) -> Connection {
  let process = @process.spawn(
    group,
    command,
    args,
    inherit_env=false,
    extra_env=env,
    stdin=FeedFromParent,
    stdout=Collect,
    cwd=cwd.clamped_view(),
    no_console_window=true,
    cancel_handler=@process.graceful_cancel(timeout=1000),
    no_wait=true,
  ) catch {
    error => raise NotInstalled("could not start `\{command}`: \{error}")
  }
  let client = @jsonrpc.Client(
    Pipes::{ reader: process.stdout.text, writer: process.stdin.text, },
    inbound_capacity=InboundCapacity,
  )
  let connection : Connection = {
    client,
    capabilities: { can_resume: false, can_load: false, images: false, },
    handled: 0L,
    drained: false,
    runner: None,
    progress: Cond(),
  }
  connection.runner = Some(
    group.spawn(no_wait=true, allow_failure=true, () => {
      {
        defer {
          process.stdin.close()
          process.stdout.close()
        }
        client.run()
      }
      let exited = @async.with_timeout_opt(ExitGraceMs, () => {
        ignore(process.wait()) catch {
          _ => ()
        }
      })
      if exited is None {
        process.cancel()
      }
    }),
  )
  group.spawn_bg(no_wait=true, () => {
    // Whoever waits for updates must also learn that no more will come.
    defer {
      connection.drained = true
      connection.progress.broadcast()
    }
    while client.recv() is Some(message) {
      connection.handle(group, message, on_update~, on_permission~)
      connection.handled += 1
      connection.progress.broadcast()
    }
  })
  errdefer client.close()
  let reply = connection.setup_request("initialize", {
    "protocolVersion": 1,
    "clientCapabilities": {
      "fs": { "readTextFile": false, "writeTextFile": false },
      "terminal": false,
    },
    "clientInfo": {
      "name": "openseek",
      "title": "OpenSeek",
      "version": client_version,
    },
  })
  guard reply is { "protocolVersion": Number(1, ..), .. } else {
    raise Gone("`\{command}` does not support ACP version 1")
  }
  connection.capabilities = Capabilities::parse(reply)
  connection
}

///|
async fn Connection::handle(
  self : Connection,
  group : @async.TaskGroup,
  message : @jsonrpc.Message,
  on_update~ : async (String, Update) -> Unit,
  on_permission~ : async (String, PermissionAsk) -> PermissionAnswer,
) -> Unit {
  match message {
    Notification(notification) =>
      if notification.method_name() == "session/update" &&
        notification.params()
        is { "sessionId": String(session), "update": update, .. } {
        on_update(session, Update::parse(update))
      }
    Request(request) =>
      if request.method_name() == "session/request_permission" &&
        string_field(request.params(), "sessionId") is Some(session) &&
        PermissionAsk::parse(request.params()) is Some(ask) {
        group.spawn_bg(no_wait=true, () => {
          let answer = on_permission(session, ask)
          self.client.respond(request, ask.wire_answer(answer))
        })
      } else {
        self.client.respond_error(
          request,
          code=-32601,
          message="Method not found",
        )
      }
  }
}

///|
/// The reply for `answer`. An answer the agent did not offer a one-time
/// option for is reported as cancelled, never widened to a standing one.
fn PermissionAsk::wire_answer(
  self : PermissionAsk,
  answer : PermissionAnswer,
) -> Json {
  let option = match answer {
    AllowOnce => self.allow_once
    RejectOnce => self.reject_once
    Withdrawn => None
  }
  match option {
    Some({ id, .. }) => { "outcome": { "outcome": "selected", "optionId": id } }
    None => { "outcome": { "outcome": "cancelled" } }
  }
}

///|
async fn Connection::request(
  self : Connection,
  method_ : String,
  params : Json,
) -> Json {
  self.client.request(method_~, params~) catch {
    @jsonrpc.Failed(code~, message~, ..) =>
      if code == AuthRequiredCode {
        raise AuthRequired(message)
      } else {
        raise Refused(message)
      }
    @jsonrpc.Closed => raise Gone("the agent process ended")
    error => raise error
  }
}

///|
/// A request nobody is watching the progress of, so it must not take forever.
async fn Connection::setup_request(
  self : Connection,
  method_ : String,
  params : Json,
) -> Json {
  let reply = @async.with_timeout_opt(SetupTimeoutMs, () => {
    self.request(method_, params)
  })
  guard reply is Some(reply) else {
    raise Gone("the agent did not answer `\{method_}`")
  }
  reply
}

///|
/// What the agent said it can do.
pub fn Connection::capabilities(self : Connection) -> Capabilities {
  self.capabilities
}

///|
fn parse_session(id : String, reply : Json) -> AgentSession {
  let modes = match reply {
    { "modes": { "availableModes": Array(modes), .. }, .. } =>
      modes.filter_map(mode => string_field(mode, "id"))
    _ => []
  }
  { id, modes, }
}

///|
/// Open a new session working in the absolute directory `cwd`.
pub async fn Connection::new_session(
  self : Connection,
  cwd~ : String,
) -> AgentSession {
  let reply = self.setup_request("session/new", { "cwd": cwd, "mcpServers": [] })
  guard string_field(reply, "sessionId") is Some(id) else {
    raise Refused("the agent opened a session without an id")
  }
  parse_session(id, reply)
}

///|
/// Reopen session `id`. An agent that can only load replays the conversation
/// as updates first; they have all been handled when this returns.
pub async fn Connection::reopen_session(
  self : Connection,
  id : String,
  cwd~ : String,
) -> AgentSession {
  let method_ = if self.capabilities.can_resume {
    "session/resume"
  } else if self.capabilities.can_load {
    "session/load"
  } else {
    raise Refused("this agent cannot continue an earlier session")
  }
  let reply = self.setup_request(method_, {
    "sessionId": id,
    "cwd": cwd,
    "mcpServers": [],
  })
  self.settle()
  parse_session(id, reply)
}

///|
/// Switch `session` to one of the modes it offers.
pub async fn Connection::set_mode(
  self : Connection,
  session : AgentSession,
  mode : String,
) -> Unit {
  ignore(
    self.setup_request("session/set_mode", {
      "sessionId": session.id,
      "modeId": mode,
    }),
  )
}

///|
/// Run one prompt turn and return how it ended. Every update the agent sent
/// before ending the turn has been handled when this returns or raises, unless
/// the agent went away, which drops what was still queued.
pub async fn Connection::prompt(
  self : Connection,
  session : AgentSession,
  blocks : Array[PromptBlock],
) -> StopReason {
  let reply = self.request("session/prompt", {
    "sessionId": session.id,
    "prompt": Json::array(blocks.map(block => block.wire())),
  }) catch {
    AuthRequired(_) | Refused(_) | Gone(_) as error => {
      self.settle()
      raise error
    }
    error => raise error
  }
  self.settle()
  guard string_field(reply, "stopReason") is Some(reason) else {
    raise Refused("the agent ended the turn without a reason")
  }
  StopReason::parse(reason)
}

///|
/// Wait until every message received so far has been handled. The reply that
/// ended a request can overtake updates the agent sent before it.
async fn Connection::settle(self : Connection) -> Unit {
  let target = self.client.inbound_count()
  while self.handled < target && !self.drained {
    self.progress.wait()
  }
}

///|
/// Ask the agent to stop `session`'s turn. The turn's `prompt` still returns,
/// with `Cancelled`, once the agent has stopped.
pub async fn Connection::cancel(
  self : Connection,
  session : AgentSession,
) -> Unit {
  self.client.notify(method_="session/cancel", params={
    "sessionId": session.id,
  })
}

///|
/// Whether the agent is gone, so a new connection is needed to go on.
pub fn Connection::is_closed(self : Connection) -> Bool {
  self.client.is_closed()
}

///|
/// Close the connection and wait for the agent to exit. It gets a moment to
/// do so by itself, to save what it was doing, before it is stopped.
pub async fn Connection::shutdown(self : Connection) -> Unit {
  self.client.close()
  if self.runner is Some(runner) {
    runner.wait() catch {
      _ => ()
    }
  }
}

///|
/// Stop talking to the agent at once; a request still waiting fails with
/// `Gone`.
pub fn Connection::abandon(self : Connection) -> Unit {
  self.client.close()
}
