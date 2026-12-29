///|
/// `openseek run [TASK…]` — a headless one-shot agent run: the answer on
/// stdout, minimal progress on stderr. With
/// `--input-format json` it reads one request from stdin instead, and with
/// `--kind` it runs a preset; see docs/protocols/run-result.md.
pub async fn run_task_command(matches : @argparse.Matches) -> Unit {
  let result_file = result_file_path(matches)
  // A launch that pins `--result-root` decides where the result may go: the
  // file must be new and inside it, and a path that is not is refused before
  // anything is written — writing there is exactly what is refused.
  let result_root = check_result_root(matches, result_file)
  // Otherwise a result left by an earlier run must not pass for this one's:
  // if this run dies before writing its own, the path is simply absent.
  if result_file is Some(path) && result_root is None {
    @fs.remove(path) catch {
      @os_error.OsError(NotFound, ..) => ()
      error => raise error
    }
  }
  // The single run's turn, as it is recorded. Read after the output scope
  // (success or failure) to say how the run ended.
  let turn = TurnRecord::{ session: None, started_after: 0, latest: None, }
  // Everything below is set inside the output scope but acted on only after
  // it: an error escaping the body would cancel the drain before the run's
  // last events reached stdout and stderr.
  let mut failure : Error? = None
  let mut invocation : Invocation? = None
  // The request's id, known as soon as its JSON is read: a refused request is
  // answered under its id too.
  let mut request_id : String? = None
  // What a preset produced: its submitted report, or `echo`'s input.
  let mut report : Json? = None
  let mut echoed : Json? = None
  // Whether the launching parent closed stdin before the run finished.
  let mut cancelled = false
  @execution.with_text_output(() => {
    try {
      let mode = input_mode(matches)
      // A run launched by a parent takes only what the launch grants.
      if mode == Managed {
        restrict_delegated_run(matches)
      }
      // --no-session contradicts an explicit --session; reject up front.
      @options.reject_session_contradiction(matches)
      // Reject contradictory or empty artifact CLI options up front.
      @options.reject_artifacts_contradiction(matches)
      // So does --inspect: there is no session to show.
      if inspect_requested(matches) &&
        matches.flags.get("no-session") is Some(true) {
        fail(
          "--inspect shows the run's session; it cannot be combined with --no-session",
        )
      }
      // So is `--approval ask` on a command that reads no commands. Rejected
      // HERE, before a session directory exists and before the model is
      // contacted: resolving it at the first turn instead left a run that
      // announced `session_started` and only then refused, which is a failure
      // the caller pays for in artifacts on disk. Read once, and passed to the
      // turn rather than parsed again.
      let approval_policy = @execution.approval_policy(
        matches,
        interactive=false,
        delegated=mode == Managed,
      )
      // Validated before the workspace is created, like the options above.
      let review_deadline_ms = @options.review_deadline_ms(matches)
      let max_context_continuations = @options.max_context_continuations(
        matches,
      )
      // The request is read and checked before the workspace or a session
      // exists, so a bad one leaves nothing behind.
      let request = read_invocation(matches, mode, on_request_id=id => {
        request_id = Some(id)
      })
      invocation = Some(request)
      // A run launched by a parent does not delegate further.
      let delegated = mode == Managed
      if @options.review_gate_enabled(matches) {
        if delegated {
          fail(
            "--review-gate is not available with --cancel-on-stdin-eof: a delegated run does not delegate further",
          )
        }
        if request.profile is Preset(_) {
          fail("--review-gate applies to general runs, not presets")
        }
      }
      let workspace_root = @setup.prepare_workspace_root(
        matches,
        log_created=true,
      )
      // One write-capable general child per workspace; see the lease.
      let lease = if delegated && request.profile is General(_) {
        Some(acquire_general_child_lease(workspace_root))
      } else {
        None
      }
      defer (if lease is Some(file) { file.close() })
      async fn execute() -> Unit {
        match request.profile {
          General(task~) =>
            run_general(
              matches,
              turn,
              task~,
              max_steps=resolved_max_steps(matches, request.requested_max_steps),
              max_context_continuations~,
              workspace_root~,
              review_deadline_ms~,
              approval_policy~,
              delegate=!delegated,
            )
          Preset(kind~, name~, input~) => {
            if !@options.mcp_config_paths(matches).is_empty() {
              @emit.emit(
                McpConfigIgnored(reason="presets use their own tools only"),
              )
            }
            match
              run_preset(
                matches,
                turn,
                kind~,
                name~,
                input~,
                requested_max_steps=request.requested_max_steps,
                workspace_root~,
              ) {
              Rejected(reason) => fail(reason)
              Ran(report=submitted) => report = submitted
              Echoed(value) => echoed = Some(value)
            }
          }
        }
      }
      guard delegated else {
        execute()
        return
      }
      // The cancel channel: the parent closing stdin means "stop now". The
      // work runs as its own task so that cancelling it leaves this scope
      // standing to report how the run ended. Its failures are caught inside
      // the task: a failed task cancels the group, and a catch around `wait`
      // would see only that cancellation.
      let mut work_failure : Error? = None
      @async.with_task_group() <| group => {
        let work = group.spawn(() => {
          execute() catch {
            error => work_failure = Some(error)
          }
        })
        group.spawn_bg(no_wait=true, allow_failure=true) <| () => {
          while @stdio.stdin.read_until(b"\n") is Some(_) {
            // Only EOF means anything; drain whatever else arrives.
          }
          work.cancel()
        }
        work.wait() catch {
          @async.WaitedTaskAlreadyCancelled => cancelled = true
          error => raise error
        }
      }
      if work_failure is Some(error) {
        raise error
      }
    } catch {
      error => failure = Some(error)
    }
  }) catch {
    // Writing stdout or stderr failed. The run cannot report through them,
    // but it still owes its result file.
    error => if failure is None { failure = Some(error) }
  }
  let preset = invocation.bind(request => request.kind_name())
  let status : @openseek_protocol.RunStatus = match (echoed, failure) {
    (Some(output), None) => Completed(output~)
    _ =>
      turn.status(failure~, cancelled~, output=answer => {
        match preset {
          Some(_) => report
          None => Some({ "answer": answer })
        }
      })
  }
  if result_file is Some(path) {
    let accounting = turn.accounting()
    write_result_file(
      path,
      {
        request_id,
        kind: preset,
        status,
        session: turn.session,
        usage: accounting.bind(turn => turn.usage),
        steps: accounting.map(turn => turn.steps),
      },
      accounting,
    )
  }
  if failure is Some(error) {
    raise error
  }
  if incomplete_reason(status) is Some(reason) {
    fail("run did not complete: \{reason}")
  }
}

///|
/// The general agent on `task`, recorded to the run's session (or in memory
/// with `--no-session`) through `turn`.
async fn run_general(
  matches : @argparse.Matches,
  turn : TurnRecord,
  task~ : String,
  max_steps~ : Int32?,
  max_context_continuations~ : Int32?,
  workspace_root~ : String,
  review_deadline_ms~ : Int32?,
  approval_policy~ : @execution.ApprovalPolicy,
  delegate~ : Bool,
) -> Unit {
  if claim_token(matches) is Some(_) {
    fail(
      "--claim is for a --kind run: the general agent starts its own session",
    )
  }
  let (retry_attempts, retry_backoff_ms) = @options.retry_overrides(matches)
  let resources : @resources.Resources = if delegate {
    @resources.default
  } else {
    Disabled
  }
  match @setup.resolved_session_id(matches) {
    None => {
      let chat = @setup.resolve_chat_runtime(matches, None)
      let client = chat.client(retry_attempts?, retry_backoff_ms?)
      let session_scratch_dir = @fs.tmpdir(prefix="openseek-session-")
      defer @async.protect_from_cancel(() => {
        @fs.remove(session_scratch_dir, recursive=true)
      })
      let system_prompt_text = @setup.configured_system_prompt(
        matches,
        chat.model,
        workspace_root~,
        session_scratch_dir~,
        resources~,
      )
      let session = @agent_session.Session(
        @agent_session.SessionId::generated(
          prefix="one-shot",
          now_ms=@env.now().reinterpret_as_int64(),
          salt=@setup.random_salt(),
        ),
        system_prompt=system_prompt_text,
      )
      let session_artifacts_dir = if !delegate ||
        @setup.artifacts_disabled(matches) {
        None
      } else {
        @setup.artifacts_dir_override(matches, workspace_root~)
      }
      // Ephemeral parent: children keep their transcripts in-memory too —
      // a sibling session of a parent that never persisted would dangle.
      run_task_turn(
        matches,
        session,
        turn~,
        append_item=(session, item) => session.append(item),
        session_scratch_dir~,
        session_artifacts_dir?,
        chat~,
        client~,
        task~,
        max_steps?,
        max_context_continuations?,
        workspace_root~,
        review_deadline_ms~,
        approval_policy~,
        delegate~,
      )
    }
    Some(id) => {
      let session_root = @setup.session_root(matches, workspace_root~)
      let store = @store.SessionStore(session_root)
      // A delegated run starts a session of its own: resuming one would let
      // its launcher append to a conversation it does not own.
      if !delegate && store.exists(id) {
        fail(
          "a delegated run starts a new session, and \{id.value()} already exists",
        )
      }
      // A resumed session keeps the model it recorded unless this run was
      // configured with another one.
      let recorded = store.model(id)
      let chat = @setup.resolve_chat_runtime(matches, recorded)
      let client = chat.client(retry_attempts?, retry_backoff_ms?)
      let writer = @setup.SessionWriter(
        store,
        id,
        chat.session_model(),
        recorded,
      )
      // Name the recording up front so a user scanning the event stream knows
      // where to find this run later (`sessions show`, the viz server, or
      // resuming by id).
      @emit.emit(
        SessionStarted(
          session=id.value(),
          session_root~,
          workspace_root=Some(workspace_root),
        ),
      )
      // --inspect: the link comes before the agent starts, so the page can be
      // open for the first step.
      if inspect_requested(matches) {
        show_in_viewer(
          @setup.session_root(matches, workspace_root~),
          id.value(),
        )
      }
      let session = @setup.load_or_new_session(
        store,
        id,
        matches,
        chat.model,
        workspace_root~,
        resources~,
      )
      let session_artifacts_dir = if !delegate ||
        @setup.artifacts_disabled(matches) {
        None
      } else {
        match @setup.artifacts_dir_override(matches, workspace_root~) {
          Some(dir) => Some(dir)
          None => Some(store.artifacts_dir(id))
        }
      }
      turn.session = Some(id.value())
      run_task_turn(
        matches,
        session,
        turn~,
        append_item=(session, item) => writer.append(session, item),
        job_log_dir=store.job_logs_dir(id),
        session_scratch_dir=store.scratch_dir(id),
        session_artifacts_dir?,
        chat~,
        client~,
        task~,
        max_steps?,
        max_context_continuations?,
        workspace_root~,
        review_deadline_ms~,
        approval_policy~,
        child_session=ChildSession(
          root=store.root(),
          parent=id.value(),
          first_free=@setup.first_free_child_ordinal(store, id.value()),
        ),
        delegate~,
      )
    }
  }
}

///|
/// A preset on `input`, recorded to a new session (or in memory with
/// `--no-session`) through `turn`. A preset's turn always starts a session of
/// its own: it cannot resume one.
async fn run_preset(
  matches : @argparse.Matches,
  turn : TurnRecord,
  kind~ : Kind,
  name~ : String,
  input~ : Json,
  requested_max_steps~ : Int32?,
  workspace_root~ : String,
) -> KindOutcome {
  let thinking = @options.thinking_mode(matches)
  let (session_id, append_item, record_model, instructions) : (
    String,
    async (@agent_session.Session, @agent_session.SessionItem) -> @agent_session.Session,
    (@store.SessionModel) -> Unit,
    (async () -> Array[@agent_runtime.SteerInput])?,
  ) = match @setup.resolved_session_id(matches) {
    None => {
      if claim_token(matches) is Some(_) {
        fail("--claim names a claimed session, so it needs --session")
      }
      let ephemeral_id = @agent_session.SessionId::generated(
        prefix=name,
        now_ms=@env.now().reinterpret_as_int64(),
        salt=@setup.random_salt(),
      )
      (
        ephemeral_id.value(),
        (session, item) => turn.record(session.append(item)),
        _ => (),
        None,
      )
    }
    Some(id) => {
      let session_root = @setup.session_root(matches, workspace_root~)
      let store = @store.SessionStore(session_root)
      // A launcher that claimed the session hands it over with its token;
      // any other existing session is refused.
      match claim_token(matches) {
        Some(token) => store.accept_claim(id, token)
        None =>
          if store.exists(id) {
            fail(
              "a --kind run starts a new session, and \{id.value()} already exists",
            )
          }
      }
      // The inbox sits beside the transcript and is opened just BEFORE the
      // first record: a session with a transcript and no inbox is then one
      // that takes no instructions, never one that has not got to it yet.
      // A preset's session is new, so it records the model it runs on with
      // its first append (`record_model` populates the resolved runtime model
      // before any append); `echo` appends nothing and records nothing.
      let writer = @setup.SessionWriter(
        store,
        id,
        { model: Deepseek(V4Flash), thinking, provider: None, },
        None,
      )
      let inbox = if kind.takes_instructions() {
        Some(store.inbox_path(id))
      } else {
        None
      }
      // Named only once something is recorded: a preset refused for want of
      // a key, or the modelless `echo`, leaves no transcript to point at.
      (
        id.value(),
        (session, item) => {
          if turn.session is None && inbox is Some(path) {
            @inbox.open(path)
          }
          let next = writer.append(session, item)
          if turn.session is None {
            // Recorded: a claimed session is an ordinary one from here on.
            if claim_token(matches) is Some(_) {
              store.settle_claim(id)
            }
            turn.session = Some(id.value())
            @emit.emit(
              SessionStarted(
                session=id.value(),
                session_root~,
                workspace_root=Some(workspace_root),
              ),
            )
            if inspect_requested(matches) {
              show_in_viewer(session_root, id.value())
            }
          }
          turn.record(next)
        },
        session_model => writer.set_model(session_model),
        inbox.map(path => {
          let reader = @inbox.Reader(path)
          let launcher = launcher_of(id.value())
          () => launcher_instructions(reader.take(), launcher)
        }),
      )
    }
  }
  kind.run(input, {
    matches,
    workspace_root,
    requested_max_steps,
    session_id,
    append_item,
    record_model,
    instructions,
  })
}

///|
/// The `--result-file` path, when one was given.
fn result_file_path(matches : @argparse.Matches) -> String? raise {
  match matches.values.get("result-file") {
    Some([path, ..]) if path.is_blank() => fail("--result-file needs a path")
    Some([path, ..]) => Some(path)
    _ => None
  }
}

///|
/// Write `result` to `path` so that a reader sees either no file or the whole
/// result: into a new, uniquely named sibling first, then renamed over `path`.
/// The sibling is created exclusively, so a run never writes into another
/// run's temporary file.
async fn write_result_file(
  path : String,
  result : @openseek_protocol.RunResult,
  accounting : TurnAccounting?,
) -> Unit {
  // An optional v1 extension: stay compatible with the published protocol
  // module used by standalone builds and existing result file readers.
  let json = result.to_json()
  if accounting is Some(turn) && json is Object(fields) {
    fields["usage_coverage"] = {
      "attempts": turn.attempts,
      "reported": turn.reported,
    }
  }
  let tmp_path = "\{path}.\{@setup.random_salt()}.tmp"
  @fs.write_text(tmp_path, json.stringify() + "\n", create_mode=CreateNew)
  errdefer (@fs.remove(tmp_path) catch { _ => () })
  @fs.rename(tmp_path, path, replace=true)
}

///|
/// Why a run that ended with `status` did not complete its task, or `None`
/// when it did.
fn incomplete_reason(status : @openseek_protocol.RunStatus) -> String? {
  match status {
    Completed(_) => None
    NoReport => Some("the run finished without submitting its report")
    ContextYield(_) =>
      Some(
        "the turn reached the model's context window and was checkpointed before the task was done",
      )
    MaxStepsExhausted => Some(@agent_session.MaxStepsExhaustedMessage)
    Aborted(reason~) => Some("aborted: \{reason}")
    Interrupted(reason~) => Some("interrupted: \{reason}")
    Failed(reason~) => Some(reason)
  }
}

///|
/// Whether `--inspect` asked to watch this run in the session viewer.
fn inspect_requested(matches : @argparse.Matches) -> Bool {
  matches.flags.get("inspect") is Some(true)
}

///|
/// The session that launched the sub-run recorded as `id`: the parent its
/// child id names. `None` for a run that is nobody's child.
fn launcher_of(id : String) -> String? {
  @openseek_protocol.split_child_session_id(id).map(pair => pair.0)
}

///|
/// The steering input `messages` amount to for a run launched by `launcher`.
///
/// Only the launcher's messages are presented. One from any other sender is
/// neither presented nor acknowledged: this build has no honest way to frame
/// it. Neither is one with a blank body — the framing has content of its own,
/// so it would supersede a report the run already submitted with an
/// instruction that says nothing.
fn launcher_instructions(
  messages : Array[@inbox.Message],
  launcher : String?,
) -> Array[@agent_runtime.SteerInput] {
  [
    for message in messages if Some(message.from) == launcher &&
    !message.text.is_blank() => launcher_instruction(message)
  ]
}

///|
/// One instruction from the launcher as the turn takes it in: a user message
/// tagged with the message's receipt, so the transcript records exactly which
/// message — whose, and which of theirs — was delivered. The framing says
/// who is speaking: a kind's system prompt describes a single task, and a
/// bare second user message would read as a contradiction of it rather than
/// as its author changing their mind.
fn launcher_instruction(message : @inbox.Message) -> @agent_runtime.SteerInput {
  let text =
    $|[New instruction from the agent that gave you this task, sent while you work. Follow it: it refines or redirects the task. Your report is still due through the same submit tool.]
    $|\{message.text}
  Prompt(Content([Text(text)]), submission_id=Some(message.receipt()))
}
