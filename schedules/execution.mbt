///|
/// Earliest useful tick. At capacity, finish re-evaluates queued work.
/// Automatic deadlines still wake us to record skipped occurrences.
pub fn wake_at(state : SchedulesReply, now : Int64) -> Int64? {
  let mut earliest : Int64? = None
  let mut manual = false
  for entry in state.entries {
    if entry.run_requested {
      manual = true
    }
    if entry.state is Active(next_at~) {
      earliest = Some(earliest.map_or(next_at, at => at.min(next_at)))
    }
  }
  if manual &&
    state.runs.count_if(run => run.status is Running) < ScheduleConcurrency &&
    state.entries.any(entry => {
      entry.run_requested && !schedule_running(state, entry.id)
    }) {
    return Some(now)
  }
  earliest
}

///|
/// Resources allocated by the host for a single execution.
pub(all) struct RunTarget {
  session : String
  workspace : String
  log_path : String?
}

///|
/// All execution parameters are fixed when the run is reserved.
pub(all) struct Launch {
  run : ScheduleRun
  spec : ScheduleSpec
  approval : String
  max_steps : Int32
  deadline : Int64
}

///|
fn fresh_id() -> String raise {
  guard @env.rand(16) is Some(bytes) else { fail("OS entropy unavailable") }
  @x_uuid.from_bytes(bytes).as_version(V4).to_string()
}

///|
/// Reserve every selected run in the returned snapshot before dispatch.
/// A host unable to resolve a workspace returns None for that occurrence.
pub fn tick(
  state : SchedulesReply,
  now : Int64,
  allocate : (ScheduleEntry, String) -> RunTarget? raise,
) -> (SchedulesReply?, Array[Launch]) raise {
  let launches : Array[Launch] = []
  let next = take_due(state, now, entry => {
    let id = fresh_id()
    guard allocate(entry, id) is Some(target) else { return false }
    let run : ScheduleRun = {
      id,
      schedule_id: entry.id,
      name: entry.spec.name,
      workspace: target.workspace,
      session: target.session,
      log_path: target.log_path,
      started_at: now,
      finished_at: None,
      status: Running,
    }
    launches.push({
      run,
      spec: entry.spec,
      approval: Approval,
      max_steps: MaxSteps,
      deadline: now + entry.spec.timeout_minutes.to_int64() * 60000,
    })
    true
  })
  guard next is Some(updated) && !launches.is_empty() else {
    return (next, launches)
  }
  (
    Some({
      ..updated,
      runs: [..state.runs, ..launches.map(start => start.run)],
    }),
    launches,
  )
}

///|
fn Launch::to_json(self : Launch) -> Json {
  {
    "id": self.run.id,
    "session": self.run.session,
    "name": self.run.name,
    "task": self.spec.task,
    "model": self.spec.model.map_or(Json::null(), model => Json(model)),
    "approval": self.approval,
    "max_steps": self.max_steps,
    "deadline": self.deadline.to_double(),
  }
}

///|
/// A durable turn result or a failure of the host itself.
#derive(Eq, Debug)
pub(all) enum TurnResult {
  Completed
  Interrupted
  Failed(String)
  HostFailure(String)
}

///|
/// The host may request termination while the executor is retiring.
pub(all) enum StopCause {
  Cancel
  Timeout
  Shutdown
}

///|
/// A committed result takes precedence over a late stop. A host error
/// without a committed result may itself be a consequence of cancellation.
pub fn run_status(result : TurnResult?, stop? : StopCause) -> ScheduleRunStatus {
  match (result, stop) {
    (Some(Completed), _) => Succeeded
    (Some(Interrupted), _) => Interrupted
    (Some(Failed(message)), _) => Failed(message)
    (_, Some(Cancel)) => Stopped
    (_, Some(Timeout)) => TimedOut
    (_, Some(Shutdown)) => Interrupted
    (Some(HostFailure(message)), None) => Failed(message)
    (None, None) => Failed("Scheduled execution failed")
  }
}
