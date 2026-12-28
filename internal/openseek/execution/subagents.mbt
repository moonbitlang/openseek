///|
/// The kinds the `subagent` tool offers, each with its step ceiling and the
/// check its report is held to at the trust boundary: the same contract the
/// child's submit tool enforced, re-checked here.
pub fn subagent_kinds() -> Array[@subagent.Kind] {
  [
    {
      name: "explore",
      ceiling: @agent_explore.default_explore_max_steps,
      takes_instructions: true,
      validate: report => {
        let _ : @agent_explore.ExploreReport = @json.from_json(report) catch {
          error => return Err("\{error}")
        }
        Ok(report)
      },
      changes_code: false,
    },
    {
      name: "review",
      ceiling: @agent_review.default_review_max_steps,
      takes_instructions: false,
      validate: report => {
        match parse_audit_report(report) {
          Ok(_) => Ok(report)
          Err(problem) => Err(problem)
        }
      },
      changes_code: false,
    },
    {
      name: "worker",
      ceiling: @agent_worker.default_worker_max_steps,
      validate: report => {
        @agent_worker.WorkerReport::parse_validated(report).map(_ => report)
      },
      takes_instructions: false,
      changes_code: true,
    },
  ]
}

///|
/// What a session that may delegate hands `build_tools` so the model can
/// start subagents: a launcher over the session's job runtime that runs this
/// engine's own binary as a managed `run` of a kind, with the session's
/// model and endpoint, in `workspace_root`, its children's sessions claimed
/// through `children`, and their result files in `result_dir`. `session`
/// reads the live session, for a script's `audit_context`.
pub fn subagents(
  scope : @agent_runtime.AgentTaskScope,
  self_exe~ : String,
  chat~ : @setup.ResolvedChatRuntime,
  workspace_root~ : String,
  children~ : @agent_subrun.ChildSession,
  result_dir~ : String,
  session~ : () -> @agent_session.Session,
) -> @subagent.Subagents {
  let (program, launch_prefix) = @setup.workflow_launch(self_exe)
  let args = [
    ..launch_prefix,
    "run",
    "--input-format",
    "json",
    "--cancel-on-stdin-eof",
    "--model",
    "\{chat.model}",
    ..if chat.api_url is Some(url) {
      ["--api-url", url]
    },
  ]
  {
    launcher: runtime => {
      Launcher(
        scope,
        runtime~,
        children~,
        program~,
        args~,
        cwd=workspace_root,
        // The parent's resolved key, under its provider's variable: a key
        // the parent got only from its command line reaches the child, and
        // an unrelated one in the environment does not win over it.
        env=child_model_env(chat),
        result_dir~,
      )
    },
    kinds: subagent_kinds(),
    notified: id => {
      let named = "subagent job \{id} "
      session()
      .events()
      .iter()
      .any(event => {
        event.item() is Runtime(notice) && notice.content().contains(named)
      })
    },
    // What a script's audit is held to, read live: the standing goal and
    // the baseline recorded with it, or null when no goal stands.
    audit_context: () => {
      let session = session()
      match session.current_goal() {
        None => Json::null()
        Some(goal) => {
          let fields : Map[String, Json] = { "goal": Json::string(goal.text()) }
          if session.current_goal_baseline() is Some(baseline) {
            fields["sha"] = Json::string(baseline.sha)
            fields["dirty"] = Json::boolean(baseline.dirty)
          }
          Json::object(fields)
        }
      }
    },
  }
}

///|
/// Carry the resolved window, thinking mode, reasoning effort, and credentials
/// across the process boundary alongside the model ID in argv. Values may have
/// come from CLI flags or the parent's session record rather than the ambient
/// environment.
fn child_model_env(chat : @setup.ResolvedChatRuntime) -> Map[String, String] {
  let env = Map([])
  env["OPENSEEK_THINKING"] = chat.thinking.to_string()
  env["OPENSEEK_REASONING_EFFORT"] = chat.reasoning_effort.unwrap_or("")
  if chat.model is Custom(_, context_window~) {
    env["OPENSEEK_CONTEXT_WINDOW"] = context_window.to_string()
  }
  match chat.auth {
    OpenAIOAuth(store_path~, ..) => {
      env["OPENSEEK_PROVIDER"] = "openai_oauth"
      env[@openai_oauth.StoreFileEnv] = store_path
    }
    StaticApiKey(key) => {
      env["OPENSEEK_PROVIDER"] = "api_key"
      env[chat.model.api_key_env()] = key
    }
  }
  env
}
