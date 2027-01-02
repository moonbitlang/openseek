// `openseek serve --agent=<name>`: the serve protocol on stdio, with another
// program's agent doing the work over ACP. Controllers see the same commands,
// events and transcript as with openseek's own engine.

///|
/// Time a cancelled turn gets to end by itself before the agent is stopped.
const CancelGraceMs : Int32 = 10000

///|
priv enum Step {
  Wire(@protocol.Command)
  TurnDone
  Shutdown
}

///|
priv enum Pending {
  Prompt(@agent_session.Content, submission_id~ : String?)
  Compact
}

///|
/// The conversation and the agent behind it.
priv struct Server {
  profile : Profile
  store : @store.SessionStore
  id : @agent_session.SessionId
  workspace_root : String
  group : @async.TaskGroup
  approval : @agent_runtime.ApprovalChannel?
  mut session : @agent_session.Session
  mut agent : (@acp.Connection, @acp.AgentSession)?
  mut turn : Turn?
  mut cancelled : Bool
  // Connecting to the agent, while that is what the turn waits for.
  mut setup : @async.Task[(@acp.Connection, @acp.AgentSession)]?
  // Questions the current turn is waiting on. A controller holds one per
  // conversation, so they are put one at a time.
  questions : Array[@async.Task[@agent_runtime.ApprovalOutcome]]
  asking : @async.Mutex
  // Updates, permission questions and the end of a turn come from different
  // tasks; whoever holds this applies its effects without interleaving.
  applying : @async.Mutex
}

///|
/// Record and report a turn's effects, in order. Each event follows the item
/// it describes, so a controller never hears of something not on record.
async fn Server::perform(
  self : Server,
  effects : (Turn) -> Array[Effect],
) -> Unit {
  self.applying.acquire()
  defer self.applying.release()
  guard self.turn is Some(turn) else { return }
  for effect in effects(turn) {
    match effect {
      Append(item) => self.session = self.store.append(self.session, item)
      Emit(event) => @emit.emit(event)
    }
  }
}

///|
async fn Server::answer(
  self : Server,
  ask : @acp.PermissionAsk,
) -> @acp.PermissionAnswer {
  guard self.turn is Some(turn) else { return Withdrawn }
  self.perform(turn => turn.asked(ask.tool))
  guard self.is_live(turn) else { return Withdrawn }
  guard ask.allow_once is Some(option) else {
    self.perform(turn => {
      turn.refuse(ask.tool.id, WiderGrant)
      []
    })
    return RejectOnce
  }
  guard self.approval is Some(channel) else { return RejectOnce }
  let call = turn.call(ask.tool.id)
  let question = self.group.spawn(no_wait=true, allow_failure=true, () => {
    self.asking.acquire()
    defer self.asking.release()
    channel.ask(permission_question(ask, option, call~))
  })
  self.questions.push(question)
  // Raises when the question was withdrawn.
  let outcome = question.wait() catch { _ => return Withdrawn }
  // An answer may have been on its way when the user cancelled.
  guard self.is_live(turn) else { return Withdrawn }
  match outcome {
    AllowedOnce => AllowOnce
    Rejected => RejectOnce
    Cancelled | Unavailable => Withdrawn
  }
}

///|
/// Whether `turn` is still running and nobody has cancelled it.
fn Server::is_live(self : Server, turn : Turn) -> Bool {
  !self.cancelled &&
  !turn.ending &&
  self.turn is Some(current) &&
  physical_equal(current, turn)
}

///|
/// Take back every question of the turn. Each has been retired on the wire
/// when this returns.
async fn Server::withdraw_questions(self : Server) -> Unit {
  let questions = self.questions.copy()
  self.questions.clear()
  for question in questions {
    question.cancel()
  }
  for question in questions {
    ignore(question.wait()) catch {
      _ => ()
    }
  }
}

///|
/// Connect to the agent and open this conversation's session with it.
async fn Server::open_agent(
  self : Server,
) -> (@acp.Connection, @acp.AgentSession) {
  if self.agent is Some((connection, _) as agent) && !connection.is_closed() {
    return agent
  }
  let profile = self.profile
  let owner = self.store.agent(self.id)
  let connection = @acp.connect(
    self.group,
    command=profile.command,
    args=profile.args,
    cwd=self.workspace_root,
    env=agent_env(@env.get_env_vars()),
    client_version=@version.VERSION,
    on_update=(session, update) => {
      if self.agent is Some((_, current)) && current.id == session {
        self.perform(turn => turn.update(update))
      }
    },
    on_permission=(session, ask) => {
      if self.agent is Some((_, current)) && current.id == session {
        self.answer(ask)
      } else {
        Withdrawn
      }
    },
  )
  errdefer connection.abandon()
  let session = match owner {
    // Never replaced by a new session when this fails: the agent would go on
    // without the conversation the user sees.
    Some(owner) =>
      connection.reopen_session(owner.agent_session, cwd=self.workspace_root)
    None => {
      let session = connection.new_session(cwd=self.workspace_root)
      self.store.save_agent(self.id, {
        agent: profile.name,
        agent_session: session.id,
      })
      session
    }
  }
  // Left in another mode an agent may approve its own actions, and nothing
  // here would show that openseek's approval setting does not apply.
  guard session.modes.contains(profile.ask_mode) else {
    raise @acp.Refused(
      "\{profile.label} no longer offers the \{profile.ask_mode} mode OpenSeek relies on to ask before changes",
    )
  }
  connection.set_mode(session, profile.ask_mode)
  self.agent = Some((connection, session))
  (connection, session)
}

///|
fn Profile::explain(self : Profile, error : Error) -> String {
  match error {
    @acp.AuthRequired(_) =>
      "\{self.label} needs you to sign in. \{self.sign_in}"
    @acp.NotInstalled(_) =>
      "`\{self.command}` could not be started. \{self.install}"
    @acp.Refused(message) | @acp.Gone(message) => "\{self.label}: \{message}"
    error => "\{self.label}: \{error}"
  }
}

///|
fn prompt_blocks(
  content : @agent_session.Content,
  images~ : Bool,
) -> Array[@acp.PromptBlock] raise {
  let blocks : Array[@acp.PromptBlock] = []
  for part in content {
    match part {
      Text(text) => blocks.push(Text(text))
      Image(image) => {
        guard images else { fail("this agent does not accept images") }
        blocks.push(
          Image(media_type=image.media_type, base64=@base64.encode(image.bytes)),
        )
      }
    }
  }
  blocks
}

///|
fn ending(reason : @acp.StopReason, label : String) -> Ending {
  match reason {
    EndTurn => Finished
    Cancelled => Interrupted
    MaxTokens => Failed("\{label} reached its token limit")
    MaxTurnRequests =>
      Failed("\{label} reached its limit of steps for one turn")
    Refusal => Failed("\{label} declined to continue")
    Other(reason) => Failed("\{label} stopped: \{reason}")
  }
}

///|
/// Run one prompt from its `User` item to its terminal event.
async fn Server::run_turn(
  self : Server,
  content : @agent_session.Content,
  submission_id : String?,
) -> Unit {
  // The cancel may have come right behind the prompt.
  if self.cancelled {
    @emit.emit(AgentAborted(reason="interrupted"))
    return
  }
  let opened = try {
    @image_validate.validate_content(content)
    let setup = self.group.spawn(no_wait=true, allow_failure=true, () => {
      self.open_agent()
    })
    self.setup = Some(setup)
    defer {
      self.setup = None
    }
    let (connection, session) = setup.wait()
    let blocks = prompt_blocks(content, images=connection.capabilities().images)
    (connection, session, blocks)
  } catch {
    _ if self.cancelled => {
      @emit.emit(AgentAborted(reason="interrupted"))
      return
    }
    error => {
      @emit.emit(AgentSetupFailed(error=self.profile.explain(error)))
      return
    }
  }
  let (connection, session, blocks) = opened
  self.session = self.store.append(
    self.session,
    User(UserMessage(content, submission_id?)),
  )
  self.turn = Some(Turn())
  defer {
    self.turn = None
  }
  self.perform(turn => turn.begin())
  let ending = if self.cancelled {
    Interrupted
  } else {
    ending(connection.prompt(session, blocks), self.profile.label) catch {
      _ if self.cancelled => Interrupted
      error => Failed(self.profile.explain(error))
    }
  }
  // The agent may have ended the turn, or died, with a question open or
  // about to be put.
  if self.turn is Some(turn) {
    turn.ending = true
  }
  self.withdraw_questions()
  self.perform(turn => turn.finish(ending))
}

///|
/// Stop the current turn. The agent is asked first, so it can leave its own
/// record of the conversation in order.
fn Server::cancel(self : Server) -> Unit {
  guard !self.cancelled else { return }
  self.cancelled = true
  if self.setup is Some(setup) {
    setup.cancel()
  }
  for question in self.questions {
    question.cancel()
  }
  let turn = self.turn
  guard self.agent is Some((connection, session)) else { return }
  self.group.spawn_bg(no_wait=true, () => {
    connection.cancel(session)
    @async.sleep(CancelGraceMs)
    // Physical identity: a later turn has its own state and keeps its agent.
    if self.turn is Some(current) &&
      turn is Some(turn) &&
      physical_equal(current, turn) {
      connection.abandon()
    }
  })
}

///|
/// Serve one durable session with the named agent.
pub async fn run(
  matches : @argparse.Matches,
  agent~ : String,
  workspace_root~ : String,
) -> Unit {
  let profile = Profile::find(agent)
  guard matches is { values: { "session"? : Some([id, ..]), .. }, .. } &&
    !id.is_blank() else {
    fail("--agent needs --session: the agent's conversation is resumed by it")
  }
  let id = @agent_session.SessionId(id.trim().to_owned())
  let store = @store.SessionStore(@setup.session_root(matches, workspace_root~))
  let recorded : @agent_session.Session? = Some(store.load(id)) catch {
    @os_error.OsError(NotFound, ..) => None
    error => raise error
  }
  match store.agent(id) {
    Some(owner) =>
      if owner.agent != profile.name {
        fail("session \{id.value()} belongs to \{owner.agent}")
      }
    None =>
      if recorded is Some(_) {
        fail("session \{id.value()} was not started with \{profile.label}")
      }
  }
  // An owner without a transcript is a session whose first prompt never got
  // through; it starts from the beginning with the same agent session.
  let session : @agent_session.Session = match recorded {
    Some(session) => session
    None =>
      Session(
        id,
        system_prompt="This conversation is run by \{profile.label}, which keeps its own instructions.",
      )
  }
  let desk = @execution.ApprovalDesk::ApprovalDesk(
    now_ms=@env.now().reinterpret_as_int64(),
  )
  // `review` has no reviewer here, so each of its questions goes to the user.
  let approval = @execution.approval_channel(
    @execution.approval_policy(matches, interactive=true),
    desk,
  )
  @async.with_task_group(group => {
    let steps : @async.Queue[Step] = Queue(kind=Unbounded)
    let server : Server = {
      profile,
      store,
      id,
      workspace_root,
      group,
      approval,
      session,
      agent: None,
      turn: None,
      cancelled: false,
      setup: None,
      questions: [],
      asking: Mutex(),
      applying: Mutex(),
    }
    group.spawn_bg(no_wait=true, () => read_commands(steps))
    server.loop_(steps, desk)
    if server.agent is Some((connection, _)) {
      connection.shutdown()
    }
    group.return_immediately()
  })
}

///|
/// Feed stdin's commands to the loop. Its end, or a line that is not JSON,
/// ends the server once the running work is done.
async fn read_commands(steps : @async.Queue[Step]) -> Unit {
  while @stdio.stdin.text.read_until("\n") is Some(line) {
    if line.is_blank() {
      continue
    }
    let json = @json.parse(line) catch {
      error => {
        @emit.emit(CommandError(error="command stream: \{error}"))
        break
      }
    }
    match @protocol.Command::parse(json) {
      Ok(command) => ignore(steps.try_put(Wire(command)))
      Err(error) => @emit.emit(CommandError(error~))
    }
  }
  ignore(steps.try_put(Shutdown))
}

///|
/// The one consumer of commands and turn completions, so both are acted on
/// in the order they happened.
async fn Server::loop_(
  self : Server,
  steps : @async.Queue[Step],
  desk : @execution.ApprovalDesk,
) -> Unit {
  let pending : Array[Pending] = []
  let mut busy = false
  let mut shutting_down = false
  for ;; {
    while !busy && !pending.is_empty() {
      match pending.remove(0) {
        Compact =>
          @emit.emit(
            CompactionFailed(
              error="\{self.profile.label} manages its own context",
            ),
          )
        Prompt(content, submission_id~) => {
          busy = true
          self.cancelled = false
          self.group.spawn_bg(no_wait=true, () => {
            defer ignore(steps.try_put(TurnDone) catch { _ => false })
            self.run_turn(content, submission_id) catch {
              // The transcript could not be written, so there is no turn to
              // go on with; the controller still has to see it end.
              error =>
                @emit.emit(
                  TurnFailed(
                    error="\{error}",
                    http_status=None,
                    error_code=None,
                  ),
                )
            }
          })
        }
      }
    }
    if shutting_down && !busy {
      return
    }
    match steps.get() {
      TurnDone => busy = false
      Shutdown => {
        shutting_down = true
        // Nobody is left to answer, and the turn must be able to end.
        desk.withdraw_all()
      }
      Wire(command) =>
        match command {
          Prompt(content~, submission_id~) =>
            pending.push(Prompt(content, submission_id~))
          Compact => pending.push(Compact)
          Cancel =>
            if busy {
              self.cancel()
            } else if pending.search_by(work => work is Prompt(_, ..))
              is Some(index) {
              ignore(pending.remove(index))
            }
          ApprovalDecision(id~, allow~) =>
            if !self.cancelled {
              desk.settle(id, allow)
            }
          // ACP has no message for input to a running turn.
          Steer(content~, submission_id~) =>
            @emit.emit(SteerDropped(content~, submission_id~))
          GoalSet(..) | GoalClear =>
            @emit.emit(
              CommandError(
                error="goals are not available with \{self.profile.label}",
              ),
            )
          JobsSnapshot(request_id~) =>
            @emit.emit(JobsSnapshot(request_id~, jobs=[]))
          JobStop(request_id~, generation~, job_id~) =>
            @emit.emit(
              JobStopResult(request_id~, generation~, job_id~, outcome=NotFound),
            )
          AnswerQuestion(answer) =>
            @emit.emit(
              QuestionAnswerRejected(
                id=answer.id,
                error="session questions are not enabled",
              ),
            )
        }
    }
  }
}
