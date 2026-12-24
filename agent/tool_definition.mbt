///|
/// The completion notice pushed to the model when a background job exits: its
/// id, terminal status, and how to read its output.
fn background_notice_text(snapshot : @bgjobs.BgJobSnapshot) -> String {
  if snapshot.subagent is Some(info) {
    let ended = match info.outcome {
      Some(outcome) => @agent_subagent.describe_outcome(outcome)
      None => "ended"
    }
    let change = @agent_subagent.brief_workspace(info.workspace).map_or("", change => {
      "; \{change}"
    })
    return "subagent job \{snapshot.id} (\{info.kind}: \{info.label}) \{ended}\{change} — read its outcome, its report and what to do with its change with job_output (job_id=\"\{snapshot.id}\")."
  }
  let status = if snapshot.cleanup_error is Some(error) {
    "cleanup failed: \{error}"
  } else {
    match snapshot.status {
      Exited(code) => "exit=\{code}"
      Stopped =>
        if snapshot.output_error is Some(error) {
          "output capture failed: \{error}"
        } else if snapshot.killed_by_output_limit {
          "killed: flooded past the output cap"
        } else if snapshot.killed_by_time_limit {
          "killed: outlived the wall-clock cap"
        } else {
          "stopped"
        }
      Running => "running"
    }
  }
  let label = match snapshot.description {
    Some(description) => "\{description} · \{snapshot.command}"
    None => snapshot.command
  }
  "background job \{snapshot.id} finished (\{status}): `\{label}` — read its output with job_output (job_id=\"\{snapshot.id}\")."
}

///|
/// Build the agent's standard tool registry bound to `runtime` and `scope`.
///
/// The returned registry contains the built-in local tools: `image`, `edit`,
/// `multi_edit`, `write`, `plan`, `goal`, `mbtx`, `job_output`,
/// `job_stop`, and `finish`. Commands are `mbtx`'s job — it compiles and
/// runs a MoonBit program that spawns processes through the shell-free
/// `moonbitlang/async/shell` API, so there is no shell tool and no shell parsing
/// anywhere in the registry. A snippet that would outlast the foreground bound
/// is detached as a background job, which `job_output` and `job_stop` then
/// watch.
/// Each tool lives in its own subpackage of `agent_tool` and exposes a
/// `definition()` constructor; this function bundles them into the `Tools`
/// value the loop dispatches against. File-oriented tools capture
/// `runtime.workspace_root()` when this function is called. The `scope`
/// parameter remains part of the API so future stateful tools can spawn bounded
/// background work under the caller-owned task scope.
///
/// Raises if the standard tool definitions contain duplicate names. Under the
/// checked-in registry that should be a programming error, not user input.
///
/// `on_background_wake`, when supplied, is called each time a background job
/// exits, so an idle controller can wake to surface the completion notice.
///
/// `subagents`, when supplied, makes the session's subagent launcher over its
/// job runtime and adds the `subagent` tool; `job_output` then answers a
/// subagent job with its outcome and report.
///
/// `extra_tools` are appended to the registry after the built-ins — the seam for
/// tools the caller builds; `Tools` still raises on any duplicate name.
///
/// `mcp_service`, when supplied, is the session's MCP host, whose handoff
/// `mbtx` gives every sandboxed script. The caller starts it over the servers
/// it connected, keeping this package free of MCP clients.
///
/// `mbtx_auto_background_after_ms`, when supplied, overrides how long a
/// runtime-backed `mbtx` run stays inline before detaching to a background job.
pub async fn build_tools(
  runtime : @agent_runtime.AgentRuntime,
  scope : @agent_runtime.AgentTaskScope,
  on_background_wake? : () -> Unit,
  mbtx_approval_guidance? : String,
  mbtx_auto_background_after_ms? : Int32,
  job_log_dir? : String,
  session_scratch_dir? : String,
  session_artifacts_dir? : String,
  extra_tools~ : Array[@agent_tool.AgentToolDefinition] = [],
  subagents? : @subagent.Subagents,
  mcp_service? : @mcphost.Service,
) -> @agent_tool.Tools {
  let workspace_root = runtime.workspace_root()
  // One session-scoped file-state gate, shared by file tools and mbtx so direct
  // and programmatic operations serialize access cleanly.
  let file_state = @agent_tool.FileStateMap()
  // Scratch files follow the scope. Adopted job logs use separate storage so
  // removing compiler/snippet scratch space cannot remove a user's log.
  let scratch = @fs.tmpdir(prefix="openseek-jobs-") catch {
    error =>
      fail(
        "cannot create background-job scratch directory; check temporary-directory space and permissions: \{error}",
      )
  }
  scope
  .group()
  .add_defer(() => {
    @async.protect_from_cancel(() => {
      @fs.remove(scratch, recursive=true) catch {
        _ => ()
      }
    })
  })
  let spill_dir = match job_log_dir {
    Some(root) => {
      // tmpdir already reserved this unique runtime name. mkdir below is
      // exclusive too: an unexpected collision fails rather than overwrites.
      let normalized = scratch.replace_all(old="\\", new="/")
      let parts = normalized.split("/").to_array()
      guard parts.last() is Some(generation) else {
        fail("missing runtime directory name")
      }
      "\{root}/\{generation}"
    }
    None => scratch
  }
  // When a background job exits on its own, push a completion notice into the
  // loop's lossless steer queue (surfaced to the model at the next step, or
  // persisted while idle) and poke the controller so an idle engine wakes to
  // drain it instead of leaving it until the next prompt.
  let mut owner : @fs.File? = None
  let prepare_output_dir : (async () -> String)? = match job_log_dir {
    None => None
    Some(root) =>
      Some(() => {
        @fs.mkdir(root, recursive=true, permission=0o700) catch {
          @os_error.OsError(AlreadyExists, ..) as error => {
            guard @fs.kind(root) is Directory else { raise error }
          }
          error => raise error
        }
        // Exclusive creation: a collision never reuses another engine's logs.
        @fs.mkdir(spill_dir, permission=0o700)
        errdefer @async.protect_from_cancel(() => {
          @fs.remove(spill_dir, recursive=true) catch {
            _ => ()
          }
        })
        let canonical = @fs.realpath(spill_dir)
        let file = @fs.open(
          "\{canonical}/owner.lock",
          mode=ReadWrite,
          create_mode=CreateNew,
          permission=0o600,
        )
        errdefer file.close()
        file.lock(Exclusive)
        owner = Some(file)
        canonical
      })
  }
  let bg_runtime = @bgjobs.BgJobRuntime(
    scope,
    spill_dir~,
    persistent_logs=job_log_dir is Some(_),
    prepare_output_dir?,
    on_job_event=(kind, job) => @emit.emit(JobChanged(kind~, job~)),
    on_job_exit=snapshot => {
      runtime.queue_steer(Notice(background_notice_text(snapshot)))
      if on_background_wake is Some(wake) {
        wake()
      }
    },
  )

  scope
  .group()
  .add_defer(() => {
    defer (if owner is Some(file) { file.close() })
    @async.protect_from_cancel(() => {
      bg_runtime.finalize()
      // No adopted execution means this generation owns no retained job log.
      // Do not infer that from missing JSON: metadata persistence can fail.
      if bg_runtime.list().is_empty() && owner is Some(file) {
        file.close()
        owner = None
        try {
          if @fs.readdir(spill_dir) == ["owner.lock"] {
            @fs.remove("\{spill_dir}/owner.lock")
            @fs.remove(spill_dir)
          }
        } catch {
          _ => () // Best effort; never remove unexpected files recursively.
        }
      }
    })
  })
  // The session's subagent launcher, when this session may delegate: its
  // children are jobs of this same runtime.
  let launcher = subagents.map(spec => (spec.launcher)(bg_runtime))
  // A directory worker an earlier engine of this session ran stopped with it,
  // and left its change in place; the transcript may never have heard how it
  // ended. Say so before the next model request, as its end notice would.
  if (subagents, job_log_dir) is (Some(spec), Some(root)) {
    let own = match spill_dir.rev_split_once("/") {
      Some((_, generation)) => generation.to_owned()
      None => spill_dir
    }
    let unreported = @agent_subagent.unreported_directory_workers(
      @bgjobs.earlier_job_records(root, own~),
      notified=spec.notified,
    )
    for text in unreported {
      runtime.queue_steer(Notice(text))
    }
    if !unreported.is_empty() && on_background_wake is Some(wake) {
      wake()
    }
  }
  let denied_writes = session_artifacts_dir.map(dir => {
    @write_scope.DeniedWriteRoots(
      [dir],
      reason="artifacts directory is managed by the artifact tool; use artifact(action=\"publish\", ...)",
    )
  })
  let image_input_supported = Ref(false)
  let file_tools = [
    @image.definition(workspace_root~),
    @edit.definition(workspace_root~, denied_writes?),
    @multi_edit.definition(workspace_root~, denied_writes?),
    @write.definition(workspace_root~, denied_writes?),
    ..match session_artifacts_dir {
      Some(artifacts_dir) =>
        [
          @artifact.definition(
            artifacts_dir~,
            workspace_root~,
            scratch_dir?=session_scratch_dir,
          ),
        ]
      None => []
    },
  ].map(tool => file_state.serialize(tool))
  let extras = extra_tools.map(tool => {
    if tool.is_concurrent_safe() {
      tool
    } else {
      file_state.serialize(tool)
    }
  })
  let program_tools = @agent_tool.Tools(
    file_tools + extras,
    image_input_supported~,
  )
  // A script reaches only the subagents it started: each program gets the
  // subagent tools bound to its own id.
  let bind = match (launcher, subagents) {
    (Some(launcher), Some(spec)) =>
      Some(
        @subagent.program_binding(
          launcher,
          bg_runtime,
          spec.kinds,
          spec.audit_context,
        ),
      )
    _ => None
  }
  let program_service = @ptc.Service::start(
    scope.group(),
    program_tools,
    image_directory=() => bg_runtime.output_directory(),
    bind?,
  )
  let program_trace : Ref[Json?] = Ref(None)
  let program_output : Ref[@bgjobs.ImageOutput?] = Ref(None)
  Tools(
    [
      ..file_tools,
      @plan.definition(),
      @goal.definition(),
      // The escalation argument exists for this registry only when the runtime
      // has somewhere to send the question — and the channel IS that fact, so
      // it is passed straight through rather than tested and rebuilt.
      // `subagents` only says whether the description teaches delegation: a
      // script starts subagents through the program tools, never by spawning.
      @mbtx.definition(
        workspace_root~,
        file_state~,
        denied_writes?,
        bg_runtime~,
        job_dir=scratch,
        scratch_dir?=session_scratch_dir,
        auto_background_after_ms?=mbtx_auto_background_after_ms,
        approval?=runtime.approval_channel(),
        approval_guidance?=mbtx_approval_guidance,
        subagents=launcher is Some(_),
        artifacts=session_artifacts_dir is Some(_),
        program_service~,
        on_program_trace=data => program_trace.val = Some(data),
        on_program_output=content => program_output.val = Some(content),
        mcp_service?,
      ),
      // Deliberately NOT told about escalation. It reports a job that already
      // ran — a policy refusal reaches it after minutes of real work — and the
      // sanctioned retry is worded for a run that did not happen. Offering it
      // here would misdescribe the state the job left behind.
      @job_output.definition(
        bg_runtime,
        subagent_report?=launcher.map(launcher => {
          session => launcher.report(session)
        }),
      ),
      @job_stop.definition(bg_runtime),
      @job_wait.definition(),
      @finish.definition(),
      ..match (launcher, subagents) {
        (Some(launcher), Some(spec)) =>
          [
            @subagent.definition(launcher, spec.kinds),
            @subagent.send_definition(launcher, spec.kinds),
          ]
        _ => []
      },
      ..extras,
    ],
    background_jobs=bg_runtime,
    program_trace~,
    program_output~,
    image_input_supported~,
  )
}

///|
/// Run a tool definition's async executor, failing the test when the tool was
/// registered with a synchronous one.
async fn run_async_tool(
  tool : @agent_tool.AgentToolDefinition,
  arguments : Json,
) -> @agent_tool.ToolAction {
  match tool.execute {
    Async(execute) => execute(arguments)
    Sync(_) => fail("\{tool.name} should be async")
  }
}

///|
/// An automatic handoff still queues a completion notice and wakes an idle
/// controller when the adopted process exits.
async test "a finished background job queues a notice and wakes the controller" {
  @async.with_task_group(group => {
    let runtime = @agent_runtime.AgentRuntime()
    let mut woke = false
    // Exercise the production registry wiring itself. Reproducing its
    // queue-steer + wake callback here would let that wiring regress while the
    // test continued to pass against its copy.
    let tools = build_tools(
      runtime,
      AgentTaskScope(group),
      mbtx_auto_background_after_ms=100,
      on_background_wake=() => woke = true,
    )
    guard tools.find("mbtx") is Some(mbtx) else { fail("mbtx tool missing") }
    // Outlast the injected 100ms foreground wait to exercise the handoff.
    // language = mbtx
    let source =
      #|---
      #|import { "moonbitlang/async" }
      #|---
      #|
      #|fn main {
      #|  @async.sleep(600)
      #|  println(1)
      #|}
    let action = run_async_tool(mbtx, { "source": source })
    guard action is Respond(output) else {
      fail("expected the run to hand off")
    }
    assert_false(output.is_error)
    assert_true(output.content.contains("moved to the background"))
    // The job exits on its own → on_job_exit wakes the controller and queues a
    // completion notice. The budget is generous because the job compiles the
    // snippet before running it, on a machine that may be running the rest of
    // the suite in parallel; the loop leaves as soon as the wake lands.
    for _ in 0..<2400 {
      if woke {
        break
      }
      @async.sleep(25)
    }
    assert_true(woke)
    let steers = runtime.drain_steers()
    assert_true(steers.any(s => s is Notice(_)))
  })
}
