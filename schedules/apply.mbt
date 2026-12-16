///|
/// Evaluate one versioned request. The caller serializes operations per owner
/// and commits the returned snapshot together with each reserved execution.
/// Starts describe the plan and execution options. Stops identify individual runs.
pub fn apply(request : Json) -> Json raise {
  let obj : Fields = @json.from_json(request)
  let version = obj.uint("version")
  guard version == 1 || version == 2 else {
    fail("unsupported schedule request version")
  }
  let state : SchedulesReply = obj.required("state")
  let now = obj.uint("now")
  let starts : Array[Json] = []
  let stops : Array[String] = []
  let release : Array[String] = []
  let mut requires_access = false
  let change : ScheduleChangeReply = match (obj.required("op") : String) {
    "save" => {
      let payload : ScheduleSavePayload = obj.required("payload")
      requires_access = payload.id is None || payload.run_now
      if version == 2 {
        guard payload.spec.workspace is None else {
          fail("expected a session-owned workspace")
        }
        save(state, payload, now, fresh_id)
      } else {
        save(state, payload, now, () => {
          let id : String = obj.required("new_id")
          guard !id.is_blank() && !state.entries.any(entry => entry.id == id) else {
            fail("expected a fresh schedule ID")
          }
          id
        })
      }
    }
    "action" => {
      let payload : ScheduleActionPayload = obj.required("payload")
      requires_access = payload.action is (Resume | Run)
      action(state, payload, now, id => stops.push(id))
    }
    "tick" if version == 2 => {
      let (next, launches) = tick(state, now, (entry, _) => {
        guard entry.spec.workspace is None else { return None }
        let session = fresh_id()
        Some({ session, workspace: session, log_path: None, })
      })
      for launch in launches {
        starts.push(launch.to_json())
      }
      Changed(next.unwrap_or(state))
    }
    "tick" => {
      let unavailable : Array[String]? = obj.optional(
        "unavailable_schedule_ids",
      )
      let blocked = Set(unavailable.unwrap_or([]))
      let next = take_due(state, now, entry => {
        if blocked.contains(entry.id) {
          return false
        }
        starts.push({
          "schedule_id": entry.id,
          "approval": Approval,
          "max_steps": MaxSteps,
          "timeout_minutes": entry.spec.timeout_minutes,
        })
        true
      })
      Changed(next.unwrap_or(state))
    }
    "recover" => {
      let mut restored = state
      if version == 2 {
        for run in state.runs {
          if run.status is Running {
            release.push(run.id)
          }
        }
        let outcomes : Array[Fields]? = obj.optional("outcomes")
        for item in outcomes.unwrap_or([]) {
          let (status, failure) = execution_result(item)
          if finish(restored, item.required("run_id"), status, now, failure?)
            is Some(next) {
            restored = next
          }
        }
      }
      Changed(recover(restored, now))
    }
    "finish" => {
      let (status, failure) = if version == 2 {
        execution_result(obj.required("outcome"))
      } else {
        let status : ScheduleRunStatus = obj.required("status")
        guard !(status is Running) else {
          fail("expected a terminal run status")
        }
        let failure = match (obj.optional("failure") : Json?) {
          None => None
          Some(raw) => {
            guard status is Failed(_) &&
              @protocol.parse(raw) is Some(TurnFailed(..) as event) else {
              fail("expected a turn_failed event for a failed execution")
            }
            Some(event)
          }
        }
        (status, failure)
      }
      let id : String = obj.required("run_id")
      match finish(state, id, status, now, failure?) {
        Some(next) => {
          release.push(id)
          Changed(next)
        }
        None => Refused(Missing)
      }
    }
    _ => fail("unknown schedule operation")
  }
  if version == 2 {
    let wake = match change {
      Changed(updated) => wake_at(updated, now)
      Refused(_) => None
    }
    return {
      "version": 2,
      "change": change.to_json(),
      "start": Json(starts),
      "stop": Json(stops),
      "release": Json(release),
      "wake_at": wake.map_or(Json::null(), at => Json(at.to_double())),
      "requires_access": requires_access,
    }
  }
  {
    "version": 1,
    "change": change.to_json(),
    "start": Json(starts),
    "stop": Json(stops),
  }
}

///|
// Interpret task facts here so that hosts never synthesize schedule statuses.
// Only a result object proves the executor finished before a concurrent stop.
fn execution_result(
  outcome : Fields,
) -> (ScheduleRunStatus, @protocol.Event?) raise {
  let stop : StopCause? = match (outcome.optional("stop") : String?) {
    Some("cancel") => Some(Cancel)
    Some("timeout") => Some(Timeout)
    Some("shutdown") => Some(Shutdown)
    None => None
    _ => fail("unknown execution stop cause")
  }
  let task : Json = outcome.optional("task").unwrap_or(Json::null())
  let error : String? = outcome.optional("error")
  let reason = match task {
    { "result": { "reason": String(message), .. }, .. }
    | { "reason": String(message), .. } => Some(message)
    _ => error
  }
  let result : TurnResult? = match task {
    { "status": "completed", "result": Object(_), .. } => Some(Completed)
    { "status": "interrupted", .. } if stop is None => Some(Interrupted)
    { "status": "interrupted", "result": Object(_), .. } => Some(Interrupted)
    { "result": Object(_), .. } =>
      Some(Failed(reason.unwrap_or("Scheduled execution failed")))
    _ => reason.map(message => HostFailure(message))
  }
  let failure = match task {
    { "result": { "failure": raw, .. }, .. } => @protocol.parse(raw)
    _ => None
  }
  (run_status(result, stop?), failure)
}
