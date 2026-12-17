///|
/// One headless turn with its own runtime, task group, and tool registry —
/// including any configured MCP servers, which connect when a script reaches
/// them, exactly as `serve` wires them.
/// The MCP connections live on the turn's task group and are torn down when the
/// turn's `with_task_group` ends. The turn record tracks each successful
/// append, including the terminal sealed before a failure or cancellation.
async fn run_task_turn(
  matches : @argparse.Matches,
  session : @agent_session.Session,
  turn~ : TurnRecord,
  append_item~ : async (@agent_session.Session, @agent_session.SessionItem) -> @agent_session.Session,
  api_key~ : String,
  auth? : @client.AuthSource,
  model~ : @deepseek.Model,
  task~ : String,
  max_steps? : Int32,
  max_context_continuations? : Int32,
  thinking~ : @deepseek.ThinkingMode,
  reasoning_effort? : String,
  api_url? : String,
  retry_attempts? : Int32,
  retry_backoff_ms? : Int32,
  workspace_root~ : String,
  review_deadline_ms~ : Int32?,
  approval_policy~ : @execution.ApprovalPolicy,
  child_session? : @agent_subrun.ChildSession,
  job_log_dir? : String,
  session_scratch_dir? : String,
  subagent_results_dir? : String,
  mcp_images_dir? : String,
  delegate~ : Bool,
) -> Unit {
  turn.started_after = session.last_sequence()
  @async.with_task_group() <| group => {
    let exe = @setup.self_executable()
    // Mirror the latest appended session so a review a snippet delegates
    // audits against the LIVE standing goal, not the turn-start snapshot.
    let mut latest_session : @agent_session.Session = session
    // `run` reads no commands, so there is nobody to ask: `--approval ask` is
    // refused where `run_task_command` reads it, and the surviving
    // policies never wait on the desk — `always` and `review` answer from the
    // channel itself (a review's unsettled question is refused), `never`
    // wires none.
    let approval = @execution.approval_channel(
      approval_policy,
      ApprovalDesk(now_ms=@env.now().reinterpret_as_int64()),
      reviewer=@execution.build_approval_reviewer(
        self_exe=exe,
        model~,
        api_key~,
        auth?,
        api_url~,
        workspace_root~,
        intent=() => @execution.approval_intent(latest_session),
        child_session?,
      ),
    )
    let runtime = @agent_runtime.AgentRuntime(workspace_root~, approval?)
    let scope = @agent_runtime.AgentTaskScope(group)
    // A delegated run starts no MCP servers its parent did not grant, and so
    // none its skills bring.
    let mcp = @execution.start_mcp(
      scope,
      @options.mcp_config_paths(matches),
      skills=if delegate {
        @setup.skill_library(matches, workspace_root~)
      } else {
        []
      },
      workspace_root~,
    )
    let extra_tools = @execution.build_extra_tools(
      model~,
      api_key~,
      deepseek_api_key?=@options.deepseek_api_key(matches),
      api_url?,
      web_search_url?=@options.web_search_url,
    )
    // Subagents, for the model and its scripts, in a run that may delegate
    // and has a durable session for its children to record to. A delegated
    // run does not delegate further: no subagents and no review gate.
    let subagents = match (child_session, subagent_results_dir) {
      (Some(children), Some(result_dir)) if delegate =>
        Some(
          @execution.subagents(
            scope,
            self_exe=exe,
            model~,
            api_key~,
            auth?,
            api_url~,
            workspace_root~,
            children~,
            result_dir~,
            session=() => latest_session,
          ),
        )
      _ => None
    }
    let tools = @agent.build_tools(
      runtime,
      scope,
      mbtx_approval_guidance?=approval_policy.mbtx_guidance(),
      extra_tools~,
      mcp_service?=mcp.serve(scope, image_directory?=mcp_images_dir),
      subagents?,
      job_log_dir?,
      session_scratch_dir?,
    )
    let on_goal_met = if delegate && @options.review_gate_enabled(matches) {
      Some(
        @execution.build_goal_met_gate(
          self_exe=exe,
          model~,
          auth?,
          api_url~,
          workspace_root~,
          review_deadline_ms?,
          child_session?,
        ),
      )
    } else {
      None
    }
    @agent.run_turn_in_scope(
      runtime~,
      scope~,
      api_key~,
      auth?,
      model~,
      session~,
      content=Content([Text(task)]),
      append_item=(current, item) => {
        latest_session = turn.record(append_item(current, item))
        latest_session
      },
      max_steps?,
      max_context_continuations?,
      thinking~,
      reasoning_effort?,
      api_url?,
      retry_attempts?,
      retry_backoff_ms?,
      tools~,
      on_goal_met?,
    )
    |> ignore
  }
}

///|
/// A single run's turn as it is recorded, so that how the run ended can be
/// read back even when the turn raised.
priv struct TurnRecord {
  /// The durable session the turn records to; `None` for `--no-session`.
  mut session : String?
  /// The session's last sequence before the turn: later events are the turn's.
  mut started_after : Int32
  /// The session after the latest append; `None` until the turn has started.
  mut latest : @agent_session.Session?
}

///|
fn TurnRecord::record(
  self : TurnRecord,
  session : @agent_session.Session,
) -> @agent_session.Session {
  self.latest = Some(session)
  session
}

///|
/// How the run ended. A turn that ended short says why itself; otherwise a
/// `failure` that escaped the run is the reason, even after a finished turn,
/// so that the status never claims success for a run that exits nonzero.
/// `cancelled` says the parent closed stdin; `output` turns a finished turn's
/// answer into what the run produced, or `None` when a preset submitted no
/// report.
fn TurnRecord::status(
  self : TurnRecord,
  failure~ : Error?,
  cancelled~ : Bool,
  output~ : (String) -> Json?,
) -> @openseek_protocol.RunStatus {
  match (self.latest.bind(session => session.last_terminal()), failure) {
    (Some(Finished(answer)), None) =>
      match output(answer) {
        Some(output) => Completed(output~)
        None => NoReport
      }
    (Some(Finished(_)) | None, Some(error)) =>
      Failed(reason=@cli.failure_message("\{error}").to_owned())
    (Some(ContextYield(reason)), _) => ContextYield(reason~)
    (Some(MaxStepsExhausted), _) => MaxStepsExhausted
    (Some(Aborted(reason)), _) => Aborted(reason~)
    (Some(Interrupted(reason)), _) => Interrupted(reason~)
    (Some(Failed(reason)), _) => Failed(reason~)
    (None, None) if cancelled =>
      Interrupted(reason="stdin closed before the run finished")
    (None, None) => Failed(reason="the turn recorded no terminal")
  }
}

///|
/// Token usage summed over the model responses the turn recorded, and how many
/// responses it recorded; `None` when the turn never started.
fn TurnRecord::accounting(
  self : TurnRecord,
) -> (@openseek_protocol.Usage, Int32)? {
  guard self.latest is Some(session) else { return None }
  let mut total : @openseek_protocol.Usage = {
    prompt_tokens: 0,
    completion_tokens: 0,
    total_tokens: 0,
    prompt_cache_hit_tokens: 0,
    prompt_cache_miss_tokens: 0,
  }
  let mut steps = 0
  for event in session.events() {
    guard event.sequence() > self.started_after && event.is_agent_step() else {
      continue
    }
    steps += 1
    guard event.item() is Assistant(message) && message.usage() is Some(usage) else {
      continue
    }
    total = {
      prompt_tokens: total.prompt_tokens + usage.prompt_tokens,
      completion_tokens: total.completion_tokens + usage.completion_tokens,
      total_tokens: total.total_tokens + usage.total_tokens,
      prompt_cache_hit_tokens: total.prompt_cache_hit_tokens +
      usage.prompt_cache_hit_tokens,
      prompt_cache_miss_tokens: total.prompt_cache_miss_tokens +
      usage.prompt_cache_miss_tokens,
    }
  }
  Some((total, steps))
}
