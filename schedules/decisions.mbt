///|
const ScheduleConcurrency = 4

///|
/// Scheduled executions run unattended.
pub const Approval : String = "never"

///|
/// Maximum number of agent steps per scheduled execution.
pub const MaxSteps : Int32 = 1000

///|
fn schedule_next(timing : ScheduleTiming, now : Int64) -> ScheduleState {
  match timing {
    Once(at) => if at > now { Active(next_at=at) } else { Completed }
    Every(minutes) => Active(next_at=now + minutes.to_int64() * 60000)
  }
}

///|
/// Settle lost executions and skip deadlines missed while the host was down.
pub fn recover(state : SchedulesReply, now : Int64) -> SchedulesReply {
  {
    entries: state.entries.map(entry => {
      let state = match entry.state {
        Active(next_at~) if next_at <= now =>
          schedule_next(entry.spec.timing, now)
        current => current
      }
      { ..entry, state, run_requested: false, }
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
  let entries = state.entries.copy()
  match payload.id {
    None => {
      let initial = schedule_next(spec.timing, now)
      guard initial is Active(..) else { return Refused(PastTime) }
      entries.push({
        id: new_id(),
        spec,
        state: initial,
        run_requested: payload.run_now,
        skipped: None,
      })
    }
    Some(id) => {
      guard entries.search_by(entry => entry.id == id) is Some(index) else {
        return Refused(Missing)
      }
      let entry = entries[index]
      guard !payload.run_now || !schedule_running(state, id) else {
        return Refused(AlreadyRunning)
      }
      // Editing the specification never resumes a pause or cancels a queued run.
      // A new future time can re-arm a completed one-time schedule.
      let updated = if entry.spec.timing == spec.timing {
        entry.state
      } else {
        let next = schedule_next(spec.timing, now)
        guard next is Active(..) else { return Refused(PastTime) }
        if entry.state is Paused(_) {
          entry.state
        } else {
          next
        }
      }
      entries[index] = {
        ..entry,
        spec,
        state: updated,
        run_requested: entry.run_requested || payload.run_now,
      }
    }
  }
  Changed({ ..state, entries, })
}

///|
fn schedule_running(state : SchedulesReply, id : String) -> Bool {
  state.runs.any(run => run.schedule_id == id && run.status is Running)
}

///|
fn ScheduleEntry::paused(
  self : ScheduleEntry,
  reason : PauseReason,
) -> ScheduleEntry {
  { ..self, state: Paused(reason), run_requested: false, }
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
      entries[index] = if entry.state is Active(..) {
        entry.paused(Manual)
      } else {
        { ..entry, run_requested: false, }
      }
    Resume =>
      match entry.state {
        Active(..) => ()
        Completed => return Refused(PastTime)
        Paused(_) => {
          let next = schedule_next(entry.spec.timing, now)
          guard next is Active(..) else { return Refused(PastTime) }
          entries[index] = { ..entry, state: next, }
        }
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
  entry.state is Active(next_at~) && next_at <= now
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
    // Waiting manual requests survive a skipped periodic deadline.
    let waiting = entry.run_requested &&
      (running || active >= ScheduleConcurrency)
    if waiting && !due {
      continue
    }
    let next = if due {
      schedule_next(entry.spec.timing, now)
    } else {
      entry.state
    }
    entries[index] = { ..entry, state: next, run_requested: waiting, }
    changed = true
    let skipped : ScheduleSkip? = if running {
      Some(PreviousRunActive)
    } else if active >= ScheduleConcurrency {
      Some(CapacityFull)
    } else if !entry.run_requested &&
      entry.state is Active(next_at=at) &&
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
        skipped: Some(WorkspaceUnavailable),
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
  failure? : @protocol.Event,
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
      TurnFailed(
        http_status=Some(402),
        error_code=Some("insufficient_credits"),
        ..
      ),
    ) {
    state.entries.map(entry => {
      if entry.id == run.schedule_id {
        entry.paused(InsufficientCredits)
      } else {
        entry
      }
    })
  } else {
    state.entries
  }
  Some({ entries, runs, })
}
