///|
/// A registered one-shot preset: a bounded agent with its own restricted tools
/// and a typed report, chosen by name. A name that is not here is an error;
/// it never falls back to the general agent, which can do more.
priv enum Kind {
  /// The read-only scout: answers a question about the workspace.
  Explore
  /// A review: the goal audit behind the review gate (`goal`), or a code
  /// review of `base...HEAD` (`base`).
  Review
  /// The reviewer behind `--approval review`: decides one permission
  /// request against the user's own words.
  Approval
  /// A write-capable child confined to a provisioned git worktree.
  Worker
  /// A candidate-only structural pattern repair.
  PatternRepair
  /// A modelless probe that echoes its input as the report.
  Echo
}

///|
fn Kind::parse(name : StringView) -> Kind? {
  match name {
    "explore" => Some(Explore)
    "review" => Some(Review)
    "approval" => Some(Approval)
    "worker" => Some(Worker)
    "pattern-repair" => Some(PatternRepair)
    "echo" => Some(Echo)
    _ => None
  }
}

///|
/// Whether a run of this kind reads instructions its launcher posts while it
/// works. A scout does: its question can be sharpened or redirected. A review
/// does not, on purpose — the party under audit is the one that would be
/// posting, and a reviewer it can talk out of a finding is not independent.
/// The rest have no launcher that watches them.
fn Kind::takes_instructions(self : Kind) -> Bool {
  self is Explore
}

///|
/// Why `input` is not this kind's input, or `None` when it is. Pure, so a
/// request can be refused before anything is created for it.
fn Kind::check_input(self : Kind, input : Json) -> String? {
  match self {
    Explore =>
      if input is { "query": String(query), .. } && !query.is_blank() {
        None
      } else {
        Some("explore requires a non-empty query")
      }
    Review =>
      match ReviewTarget::parse(input) {
        Ok(_) => None
        Err(reason) => Some(reason)
      }
    Approval =>
      match @agent_approval.ReviewRequest::parse(input) {
        Ok(_) => None
        Err(reason) => Some(reason)
      }
    Worker =>
      match @agent_worker.WorkerInput::parse(input) {
        Ok(_) => None
        Err(reason) => Some(reason)
      }
    PatternRepair =>
      if input
        is {
          "pattern": String(pattern),
          "instruction": String(instruction),
          ..
        } &&
        !pattern.is_blank() &&
        !instruction.is_blank() {
        None
      } else {
        Some("pattern-repair requires pattern and instruction")
      }
    Echo => None
  }
}

///|
/// What a `review` request asks for: exactly one of a goal to audit the
/// worktree against, or a base ref whose `base...HEAD` diff to review.
priv enum ReviewTarget {
  Goal(goal~ : String, baseline~ : @agent_session.GoalBaseline?)
  Base(String)
}

///|
fn ReviewTarget::parse(input : Json) -> Result[ReviewTarget, String] {
  match input {
    { "goal": _, "base": _, .. } =>
      Err("review takes a goal or a base, not both")
    { "goal": String(goal), .. } if !goal.is_blank() => {
      let baseline : @agent_session.GoalBaseline? = match input {
        { "sha": String(sha), "dirty": dirty, .. } =>
          Some({ sha, dirty: dirty is True, })
        _ => None
      }
      Ok(Goal(goal~, baseline~))
    }
    { "base": String(base), .. } if !base.is_blank() => Ok(Base(base))
    _ => Err("review requires a non-empty goal or base")
  }
}

///|
/// How running a kind went, short of an error (errors raise).
priv enum KindOutcome {
  /// The input was refused before any model was contacted; says why.
  Rejected(String)
  /// The kind's model turn ran; `report` is what it submitted, if anything.
  Ran(report~ : Json?)
  /// The modelless `echo` kind returned its input.
  Echoed(Json)
}

///|
/// What a kind's run needs from its launch. `requested_max_steps` is the
/// caller's per-request step ceiling, when its request carried one.
priv struct KindLaunch {
  matches : @argparse.Matches
  thinking : @deepseek.ThinkingMode
  workspace_root : String
  requested_max_steps : Int32?
  session_id : String
  append_item : async (@agent_session.Session, @agent_session.SessionItem) -> @agent_session.Session
  record_model : (@store.SessionModel) -> Unit
  /// What arrived in this run's inbox since the last call, as steering
  /// input, when the kind takes instructions and the run has a session to
  /// keep an inbox in.
  instructions : (async () -> Array[@agent_runtime.SteerInput])?
}

///|
/// The step ceiling for one kind run: `resolved_max_steps`, else the kind's
/// own default.
fn step_ceiling(
  matches : @argparse.Matches,
  requested : Int32?,
  default : Int32,
) -> Int32 raise {
  resolved_max_steps(matches, requested).unwrap_or(default)
}

///|
/// Run `kind` on `input` in this process. Input is validated before an API key
/// is required, so a miswired caller learns the exact defect even keylessly.
/// Every model-driven kind but `approval`, `worker`, and `pattern-repair` gets
/// its own scratch lab: a temporary directory where the otherwise read-only
/// child may scaffold projects and write source to check its claims.
async fn Kind::run(
  self : Kind,
  input : Json,
  launch : KindLaunch,
) -> KindOutcome {
  if self.check_input(input) is Some(reason) {
    return Rejected(reason)
  }
  let { matches, thinking, workspace_root, .. } = launch
  let (retry_attempts, retry_backoff_ms) = @options.retry_overrides(matches)
  let compaction_limit = @options.compaction_limit(matches)
  async fn resolve_runtime() -> (
    @deepseek.Model,
    String,
    @client.AuthSource?,
    String?,
  ) {
    let resolved = @setup.resolve_chat_runtime(matches, None)
    (launch.record_model)(resolved.session_model())
    (resolved.model, resolved.api_key, resolved.auth, resolved.api_url)
  }
  match self {
    Explore => {
      let (model, api_key, auth, api_url) = resolve_runtime()
      let scratch_dir = @setup.new_scratch_lab("openseek-explore-lab-")
      defer @async.protect_from_cancel(() => {
        @setup.remove_scratch_lab(scratch_dir)
      })
      let report = @agent_explore.run_child(
        input,
        api_key~,
        auth?,
        model~,
        max_steps=step_ceiling(
          matches,
          launch.requested_max_steps,
          @agent_explore.default_explore_max_steps,
        ),
        compaction_limit?,
        thinking~,
        api_url?,
        retry_attempts?,
        retry_backoff_ms?,
        workspace_root~,
        session_id=launch.session_id,
        append_item=launch.append_item,
        scratch_dir~,
        instructions?=launch.instructions,
      )
      Ran(report=report.map(report => Json(report)))
    }
    Review => {
      let target = match ReviewTarget::parse(input) {
        Ok(target) => target
        Err(reason) => return Rejected(reason)
      }
      let (model, api_key, auth, api_url) = resolve_runtime()
      let scratch_dir = @setup.new_scratch_lab("openseek-review-lab-")
      defer @async.protect_from_cancel(() => {
        @setup.remove_scratch_lab(scratch_dir)
      })
      let report = match target {
        Goal(goal~, baseline~) =>
          @agent_review.run_goal_audit(
            goal~,
            baseline~,
            api_key~,
            auth?,
            model~,
            max_steps=step_ceiling(
              matches,
              launch.requested_max_steps,
              @agent_review.default_audit_max_steps,
            ),
            compaction_limit?,
            thinking~,
            api_url?,
            retry_attempts?,
            retry_backoff_ms?,
            workspace_root~,
            session_id=launch.session_id,
            append_item=launch.append_item,
            scratch_dir~,
          )
        Base(base) =>
          @agent_review.run_review(
            base~,
            api_key~,
            auth?,
            model~,
            max_steps=step_ceiling(
              matches,
              launch.requested_max_steps,
              @agent_review.default_review_max_steps,
            ),
            compaction_limit?,
            thinking~,
            api_url?,
            retry_attempts?,
            retry_backoff_ms?,
            workspace_root~,
            session_id=launch.session_id,
            append_item=launch.append_item,
            scratch_dir~,
          )
      }
      Ran(report=report.map(report => Json(report)))
    }
    Approval => {
      let request = match @agent_approval.ReviewRequest::parse(input) {
        Ok(request) => request
        Err(reason) => return Rejected(reason)
      }
      let (model, api_key, auth, api_url) = resolve_runtime()
      // No scratch lab: the one experiment a reviewer might want — running
      // the operation under review — is the harm the review exists to
      // prevent.
      let verdict = @agent_approval.run_approval_review(
        request~,
        api_key~,
        auth?,
        model~,
        max_steps=step_ceiling(
          matches,
          launch.requested_max_steps,
          @agent_approval.default_approval_review_max_steps,
        ),
        compaction_limit?,
        thinking~,
        api_url?,
        retry_attempts?,
        retry_backoff_ms?,
        workspace_root~,
        session_id=launch.session_id,
        append_item=launch.append_item,
      )
      Ran(report=verdict.map(verdict => Json(verdict)))
    }
    Worker => {
      let (model, api_key, auth, api_url) = resolve_runtime()
      // No scratch lab: the worker's whole worktree is writable, and its
      // geometry (worktree, denied roots, allowed paths) arrives in the
      // input from the worker controller — the child enforces with what it
      // was handed rather than deriving anything itself.
      match
        @agent_worker.run_child(
          input,
          api_key~,
          auth?,
          model~,
          max_steps=step_ceiling(
            matches,
            launch.requested_max_steps,
            @agent_worker.default_worker_max_steps,
          ),
          compaction_limit?,
          thinking~,
          api_url?,
          retry_attempts?,
          retry_backoff_ms?,
          session_id=launch.session_id,
          append_item=launch.append_item,
        ) {
        Ok(report) => Ran(report=report.map(report => Json(report)))
        Err(reason) => Rejected(reason)
      }
    }
    PatternRepair => {
      guard input
        is {
          "pattern": String(pattern),
          "instruction": String(instruction),
          ..
        } else {
        return Rejected("pattern-repair requires pattern and instruction")
      }
      let (model, api_key, auth, api_url) = resolve_runtime()
      let report = @agent_pattern_repair.run(
        pattern,
        instruction,
        api_key~,
        auth?,
        model~,
        // Pattern repair is bounded by its host's wall timeout. Keep the
        // agent loop unbounded by default so a repair can validate, inspect
        // the diagnostic, and retry as many times as needed.
        max_steps=step_ceiling(
          matches,
          launch.requested_max_steps,
          @agent.unbounded_max_steps,
        ),
        compaction_limit?,
        thinking~,
        api_url?,
        retry_attempts?,
        retry_backoff_ms?,
        workspace_root~,
        session_id=launch.session_id,
        append_item=launch.append_item,
      )
      Ran(report=report.map(report => Json(report)))
    }
    Echo => {
      // Two canned events plus the input echoed back: enough to exercise
      // spawn, drain, accounting, and the typed report channel end to end.
      @emit.emit(AgentStep(step=1))
      @emit.emit(
        Usage(usage={
          prompt_tokens: 7,
          completion_tokens: 3,
          total_tokens: 10,
          prompt_cache_hit_tokens: 0,
          prompt_cache_miss_tokens: 7,
        }),
      )
      Echoed(input)
    }
  }
}
