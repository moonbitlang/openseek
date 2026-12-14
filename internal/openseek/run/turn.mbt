///|
/// A general run shares its runtime, task group, and tools across turns so
/// background jobs, child sessions and MCP connections survive continuation.
async fn run_task_turns(
  matches : @argparse.Matches,
  session : @agent_session.Session,
  turn~ : TurnRecord,
  append_item~ : async (@agent_session.Session, @agent_session.SessionItem) -> @agent_session.Session,
  api_key~ : String,
  auth? : @client.AuthSource,
  model~ : @deepseek.Model,
  task~ : String,
  auto_continue~ : Bool,
  max_steps? : Int32,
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
  session_scratch_dir~ : String,
  delegate~ : Bool,
) -> Unit {
  turn.run_started_after = session.last_sequence()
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
    let subagents = child_session
      .filter(_ => delegate)
      .map(children => {
        @execution.subagents(
          scope,
          self_exe=exe,
          model~,
          api_key~,
          auth?,
          api_url~,
          workspace_root~,
          children~,
          result_dir="\{session_scratch_dir}/subagent-results",
          session=() => latest_session,
        )
      })
    let tools = @agent.build_tools(
      runtime,
      scope,
      mbtx_approval_guidance?=approval_policy.mbtx_guidance(),
      extra_tools~,
      mcp_service?=mcp.serve(
        scope,
        image_directory="\{session_scratch_dir}/mcp-images",
      ),
      subagents?,
      job_log_dir?,
      session_scratch_dir~,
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
    for prompt = task, remaining = @options.RunAutoContinueMaxTurns {
      turn.turn_started_after = latest_session.last_sequence()
      let next = @agent.run_turn_in_scope(
        runtime~,
        scope~,
        api_key~,
        auth?,
        model~,
        session=latest_session,
        content=Content([Text(prompt)]),
        append_item=(current, item) => {
          latest_session = turn.record(append_item(current, item))
          latest_session
        },
        max_steps?,
        thinking~,
        reasoning_effort?,
        api_url?,
        retry_attempts?,
        retry_backoff_ms?,
        tools~,
        on_goal_met?,
      )
      // A normal finish can also write a checkpoint. Only the terminal
      // tells us whether the context limit interrupted this turn.
      guard auto_continue && next.last_terminal() is Some(ContextYield(_)) else {
        break
      }
      if remaining == 0 {
        turn.auto_continue_exhausted = true
        break
      }
      continue @agent_session.ContextContinuePrompt, remaining - 1
    }
  }
}

///|
/// One run's recording, including any automatic turns. The latest terminal
/// determines the result even when the last turn raised.
priv struct TurnRecord {
  /// The durable session the turn records to; `None` for `--no-session`.
  mut session : String?
  /// The session's last sequence before the first turn of this run.
  mut run_started_after : Int32
  /// Exclude the previous terminal even if the next user append fails.
  mut turn_started_after : Int32
  /// The session after the latest append; `None` until the turn has started.
  mut latest : @agent_session.Session?
  /// The last allowed extra turn also ended at the context limit.
  mut auto_continue_exhausted : Bool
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
  let terminal = self.latest
    .filter(session => session.last_sequence() > self.turn_started_after)
    .bind(session => session.last_terminal())
  match (terminal, failure) {
    (Some(Finished(answer)), None) =>
      match output(answer) {
        Some(output) => Completed(output~)
        None => NoReport
      }
    (Some(Finished(_)) | None, Some(error)) =>
      Failed(reason=@cli.failure_message("\{error}").to_owned())
    (Some(ContextYield(_)), None) if self.auto_continue_exhausted =>
      Failed(
        reason="auto-continue budget exhausted after \{@options.RunAutoContinueMaxTurns} extra turns",
      )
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
/// Token usage and response count across this run's turns, excluding history
/// from a resumed session.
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
    guard event.sequence() > self.run_started_after && event.is_agent_step() else {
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
