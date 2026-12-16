///|
async fn Schedules::execute(
  self : Schedules,
  entry : @protocol.ScheduleEntry,
  run : @protocol.ScheduleRun,
  on_finished? : (@protocol.ScheduleRun) -> Unit,
  timeout_ms? : Int32,
  sink? : EventSink,
  on_workspaces? : (Array[String]) -> Unit,
) -> Unit {
  // Local launches always allocate a log file when reserving the run.
  let log_path = run.log_path.unwrap()
  let mut status : @protocol.ScheduleRunStatus = Stopped
  @async.with_task_group(group => {
    let record_guard = self.manager.begin_record_op(run.session)
    defer self.manager.end_record_op(run.session, record_guard)
    // The follower outlives the timed writer scope so Stop and timeout can
    // reap the CLI first, then drain its last durable commits.
    defer (if self.manager.followers.get(run.session) is Some(follower) {
      discard_follower_startup(self.manager, follower)
    })
    let result : @protocol.ScheduleRunStatus = try {
      @fs.write_text(
        log_path,
        "Starting scheduled task\n",
        create_mode=CreateOrTruncate,
        permission=0o600,
      )
      match
        @async.with_timeout_opt(
          timeout_ms.unwrap_or(entry.spec.timeout_minutes * 60000),
          () => {
            self.run_cli(
              group,
              entry.spec,
              run,
              log_path,
              sink?,
              on_workspaces?,
            )
          },
        ) {
        Some(code) => scheduled_session_result(run, exit_code=code)
        None => TimedOut
      }
    } catch {
      error => Failed("\{error}")
    }
    if self.manager.followers.get(run.session) is Some(follower) {
      stop_follower_instance(self.manager, follower, writer_exited=true) catch {
        error =>
          if @xlog.warn() is Some(event) {
            event
            ..write_object_begin()
            ..write_object_field("event", "schedule_final_scan_failed")
            ..write_object_field("message", "\{error}")
            .write_object_end()
          }
      }
    }
    status = result
  }) catch {
    error => status = Failed("\{error}")
  }
  self.processes.remove(run.id)
  let status : @protocol.ScheduleRunStatus = if self.stopped.contains(run.id) {
    Stopped
  } else {
    status
  }
  self.stopped.remove(run.id)
  if status is Failed(message) {
    @fs.write_text(
      log_path,
      "\nFailed: \{message}\n",
      create_mode=OpenOrCreate,
      append=true,
      permission=0o600,
    ) catch {
      error =>
        if @xlog.warn() is Some(event) {
          event
          ..write_object_begin()
          ..write_object_field("event", "schedule_log_write_failed")
          ..write_object_field("message", "\{error}")
          .write_object_end()
        }
    }
  }
  for ;; {
    @async.protect_from_cancel(() => {
      self.lock.acquire()
      defer self.lock.release()
      let state = self.load()
      if @schedules.finish(state, run.id, status, @async.now()) is Some(next) {
        self.commit(next)
        if on_finished is Some(notify) &&
          next.runs.search_by(item => item.id == run.id) is Some(index) {
          notify(next.runs[index])
        }
      }
    }) catch {
      error => {
        if @xlog.warn() is Some(event) {
          event
          ..write_object_begin()
          ..write_object_field("event", "schedule_result_save_failed")
          ..write_object_field("message", "\{error}")
          .write_object_end()
        }
        @async.sleep(5000)
        continue
      }
    }
    break
  }
}

///|
// async 0.21 exposes abandoned stdin cleanup only through its deprecated
// close method; retain it until the dependency supplies a replacement.
#warnings("-deprecated")
async fn Schedules::run_cli(
  self : Schedules,
  follower_group : @async.TaskGroup,
  spec : @protocol.ScheduleSpec,
  run : @protocol.ScheduleRun,
  log_path : String,
  sink? : EventSink,
  on_workspaces? : (Array[String]) -> Unit,
) -> Int32 {
  if spec.workspace is None {
    let directory = @pathx.Absolute::parse_resource_path(run.workspace)
    @fsx.ensure_dir(directory.to_path())
    self.manager.workspaces.register_task_directory(directory, on_committed=paths => {
      if on_workspaces is Some(notify) {
        notify(paths.map(path => path.resource_path()))
      }
    })
  }
  let config = serve_config(
    spec.task,
    self.manager,
    model?=spec.model,
    max_steps=@schedules.MaxSteps,
    session=run.session,
    workspace=run.workspace,
  )
  guard config.cwd is Some(cwd) && @fs.kind(cwd.to_string()) is Directory else {
    raise EngineError("The scheduled project's directory is unavailable")
  }
  let env = engine_process_env(
    config,
    self.manager.runtime_dir,
    host_mcp?=self.manager.mcp.server,
    global_skills_dir?=self.manager.global_skills_dir(),
    bundled_resources=self.manager.bundled_resources,
    source=self.manager.moonbit,
  )
  let args = [
    "run",
    "--session=\{run.session}",
    "--dir=.",
    "--approval=\{@schedules.Approval}",
  ]
  if config.session_root is Some(root) {
    args.push("--session-root=\{root}")
  }
  // A scheduled run uses the same MCP servers a conversation does.
  args.append(
    engine_mcp_args(
      config?=resolved_mcp_config(self.manager.workspaces),
      skills_dir?=self.manager.skills_dir,
      env~,
      host_mcp=self.manager.mcp.server is Some(_),
    ),
  )
  args.append(["--", spec.task])
  if self.stopped.contains(run.id) {
    return 0
  }
  // File redirection keeps memory bounded and never leaves a pipe undrained.
  // It appends after the header `execute` wrote when the run started.
  let output = @process.redirect_to_file(
    log_path,
    append=true,
    create_mode=OpenOrCreate,
    permission=0o600,
  )
  defer output.close()
  let mut code = 0
  @async.with_task_group(group => {
    if self.stopped.contains(run.id) {
      return
    }
    if sink is Some(sink) {
      ignore(
        ensure_follower(
          sink~,
          group=follower_group,
          manager=self.manager,
          config~,
        ),
      )
    }
    let process = @process.spawn(
      group,
      config.engine,
      args,
      stdin=Empty,
      stdout=Shared(output),
      stderr=Shared(output),
      cwd=cwd.to_string(),
      extra_env=env,
      inherit_env=false,
      no_console_window=true,
      // The CLI runtime cancels its tools, whose default grace is 5s.
      // Leave time for their kill/reap barriers before killing the CLI.
      cancel_handler=@process.graceful_cancel(timeout=10000),
    )
    self.processes[run.id] = process
    if self.stopped.contains(run.id) {
      process.cancel()
    }
    code = process.wait()
  })
  code
}

///|
// The CLI exits non-zero whenever its turn did not complete, so the exit code
// alone cannot say why. The session's durable terminal can: reuse it instead of
// parsing logs, and fall back to the exit code only when the turn has none.
async fn scheduled_session_result(
  run : @protocol.ScheduleRun,
  exit_code~ : Int32,
) -> @protocol.ScheduleRunStatus {
  let workspace = @pathx.Absolute::parse_resource_path(run.workspace)
  let store = @store.SessionStore(@workspaces.store_root(workspace).to_string())
  // A CLI that failed before its first append left no session: that is a
  // turn without a terminal, and the exit code explains it. Any other load
  // failure is real and still raises.
  let terminal = store.load(SessionId(run.session)).last_terminal() catch {
      @os_error.OsError(NotFound, ..) => None
      error => raise error
    }
  schedule_run_status(terminal, exit_code~)
}

///|
fn schedule_run_status(
  terminal : @agent_session.TurnTerminal?,
  exit_code~ : Int32,
) -> @protocol.ScheduleRunStatus {
  match terminal {
    Some(Finished(_)) if exit_code == 0 => Succeeded
    Some(Interrupted(_)) => Interrupted
    Some(ContextYield(_)) =>
      Failed(
        "Stopped at the model's context window before the task was done; see the run log",
      )
    Some(MaxStepsExhausted) => Failed(@agent_session.MaxStepsExhaustedMessage)
    Some(Failed(message)) | Some(Aborted(message)) => Failed(message)
    None if exit_code == 0 =>
      Failed("CLI exited without a completed session; see the run log")
    Some(Finished(_)) | None =>
      Failed("CLI exited with code \{exit_code}; see the run log")
  }
}
