///|
const ScheduleConcurrency = 4

///|
/// Scheduled executions run unattended.
pub const Approval : String = "never"

///|
/// Maximum number of agent steps per scheduled execution.
pub const MaxSteps : Int32 = 1000

///|
fn schedule_next(timing : ScheduleTiming, now : Int64) -> Int64? {
  match timing {
    Once(at) => if at > now { Some(at) } else { None }
    Every(minutes) => Some(now + minutes.to_int64() * 60000)
  }
}

///|
/// Settle lost executions and skip deadlines missed while the host was down.
pub fn recover(state : SchedulesReply, now : Int64) -> SchedulesReply {
  {
    entries: state.entries.map(entry => {
      if entry.enabled {
        let next_at = match entry.next_at {
          Some(at) if at > now => Some(at)
          _ => schedule_next(entry.spec.timing, now)
        }
        { ..entry, next_at, run_requested: false, enabled: next_at is Some(_), }
      } else {
        { ..entry, run_requested: false, }
      }
    }),
    runs: state.runs.map(run => {
      if run.status is Running {
        { ..run, status: Interrupted, finished_at: Some(now), }
      } else {
        run
      }
    }),
  }
}

///|
/// Apply an already validated save without shifting an unchanged deadline.
pub fn save(
  state : SchedulesReply,
  payload : ScheduleSavePayload,
  now : Int64,
  new_id : () -> String raise,
) -> ScheduleChangeReply raise {
  let spec = payload.spec
  let previous = match payload.id {
    Some(id) => {
      guard state.entries.search_by(entry => entry.id == id) is Some(index) else {
        return Refused(Missing)
      }
      Some(state.entries[index])
    }
    None => None
  }
  // An edit that leaves the timing alone keeps the pending deadline:
  // renaming an hourly task must not push its next run an hour away.
  let next_at = match previous {
    Some(entry) if entry.spec.timing == spec.timing &&
      entry.next_at is Some(at) &&
      at > now => Some(at)
    _ => schedule_next(spec.timing, now)
  }
  guard next_at is Some(_) else { return Refused(PastTime) }
  let id = match previous {
    Some(entry) => entry.id
    None => new_id()
  }
  guard !payload.run_now || !schedule_running(state, id) else {
    return Refused(AlreadyRunning)
  }
  let entry : ScheduleEntry = {
    id,
    spec,
    enabled: true,
    run_requested: payload.run_now,
    skipped: None,
    next_at,
  }
  let entries = state.entries.copy()
  match entries.search_by(entry => entry.id == id) {
    Some(index) => entries[index] = entry
    None => entries.push(entry)
  }
  Changed({ ..state, entries, })
}

///|
fn schedule_running(state : SchedulesReply, id : String) -> Bool {
  state.runs.any(run => run.schedule_id == id && run.status is Running)
}

///|
/// Apply a control request. A stop identifies the exact active run to cancel.
pub fn action(
  state : SchedulesReply,
  payload : ScheduleActionPayload,
  now : Int64,
  stop : (String) -> Unit,
) -> ScheduleChangeReply {
  guard state.entries.search_by(entry => entry.id == payload.id) is Some(index) else {
    return Refused(Missing)
  }
  let entry = state.entries[index]
  let entries = state.entries.copy()
  match payload.action {
    Pause =>
      entries[index] = {
        ..entry,
        enabled: false,
        run_requested: false,
        next_at: None,
      }
    Resume => {
      let next_at = schedule_next(entry.spec.timing, now)
      guard next_at is Some(_) else { return Refused(PastTime) }
      entries[index] = { ..entry, enabled: true, next_at, }
    }
    Run => {
      guard !schedule_running(state, entry.id) else {
        return Refused(AlreadyRunning)
      }
      guard !entry.run_requested else { return Refused(AlreadyQueued) }
      entries[index] = { ..entry, run_requested: true, }
    }
    Stop =>
      for run in state.runs {
        if run.schedule_id == entry.id && run.status is Running {
          stop(run.id)
        }
      }
    Delete => {
      guard !schedule_running(state, entry.id) else {
        return Refused(StopBeforeDelete)
      }
      ignore(entries.remove(index))
    }
  }
  Changed({ ..state, entries, })
}

///|
/// Whether `entry`'s own timing has come due by `now`.
fn schedule_due(entry : ScheduleEntry, now : Int64) -> Bool {
  entry.enabled && entry.next_at is Some(at) && at <= now
}

///|
/// Select starts and advance due entries. The host reserves each start before
/// committing the new state. An unavailable workspace consumes no capacity.
pub fn take_due(
  state : SchedulesReply,
  now : Int64,
  reserve : (ScheduleEntry) -> Bool raise,
) -> SchedulesReply? raise {
  // Most ticks find nothing to start; skip the copies below for them.
  guard state.entries.any(entry => {
    entry.run_requested || schedule_due(entry, now)
  }) else {
    return None
  }
  let entries = state.entries.copy()
  let mut active = state.runs.count_if(run => run.status is Running)
  let mut changed = false
  for index, entry in entries {
    let due = schedule_due(entry, now)
    guard entry.run_requested || due else { continue }
    let running = schedule_running(state, entry.id)
    // Explicit Run now waits for capacity. Periodic ticks never build a backlog.
    if entry.run_requested && (running || active >= ScheduleConcurrency) {
      continue
    }
    let next_at = if due {
      schedule_next(entry.spec.timing, now)
    } else {
      entry.next_at
    }
    entries[index] = {
      ..entry,
      next_at,
      run_requested: false,
      enabled: entry.enabled && next_at is Some(_),
    }
    changed = true
    let skipped : ScheduleSkip? = if running {
      Some(PreviousRunActive)
    } else if active >= ScheduleConcurrency {
      Some(CapacityFull)
    } else if !entry.run_requested &&
      entry.next_at is Some(at) &&
      now - at > 60000 {
      Some(MissedTime)
    } else {
      None
    }
    entries[index] = { ..entries[index], skipped, }
    guard skipped is None else { continue }
    if reserve(entry) {
      active += 1
    } else {
      entries[index] = {
        ..entries[index],
        skipped: Some(AutomaticFolderUnavailable),
      }
    }
  }
  if changed {
    Some({ ..state, entries, })
  } else {
    None
  }
}

///|
/// Settle a running execution at most once. Only an explicit quota error
/// pauses the plan. A late completion cannot affect a subsequent execution.
pub fn finish(
  state : SchedulesReply,
  id : String,
  status : ScheduleRunStatus,
  now : Int64,
  failure? : Json,
) -> SchedulesReply? {
  guard !(status is Running) else { return None }
  guard state.runs.search_by(run => run.id == id && run.status is Running)
    is Some(index) else {
    return None
  }
  let run = state.runs[index]
  let runs = state.runs.copy()
  runs[index] = { ..run, status, finished_at: Some(now), }
  let entries = if status is Failed(_) &&
    failure
    is Some(
      {
        "event": "turn_failed",
        "http_status": 402,
        "error_code": "insufficient_credits",
        ..
      },
    ) {
    state.entries.map(entry => {
      if entry.id == run.schedule_id {
        { ..entry, enabled: false, run_requested: false, next_at: None, }
      } else {
        entry
      }
    })
  } else {
    state.entries
  }
  Some({ entries, runs, })
}
