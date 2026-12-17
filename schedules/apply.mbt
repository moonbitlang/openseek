///|
/// Evaluate one versioned request. The caller serializes operations per owner
/// and commits the returned snapshot together with each reserved execution.
/// Starts describe the plan and execution options. Stops identify individual runs.
pub fn apply(request : Json) -> Json raise {
  let obj : Fields = @json.from_json(request)
  guard obj.uint("version") == 2 else {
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
      guard payload.spec.workspace is None else {
        fail("expected a session-owned workspace")
      }
      save(state, payload, now, fresh_id)
    }
    "action" => {
      let payload : ScheduleActionPayload = obj.required("payload")
      requires_access = payload.action is (Resume | Run)
      action(state, payload, now, id => stops.push(id))
    }
    "tick" => {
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
    "recover" => {
      let mut restored = state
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
      Changed(recover(restored, now))
    }
    "finish" => {
      let (status, failure) = execution_result(obj.required("outcome"))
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
  let wake = match change {
    Changed(updated) => wake_at(updated, now)
    Refused(_) => None
  }
  {
    "version": 2,
    "change": change.to_json(),
    "start": Json(starts),
    "stop": Json(stops),
    "release": Json(release),
    "wake_at": wake.map_or(Json::null(), at => Json(at.to_double())),
    "requires_access": requires_access,
  }
}

///|
// Interpret task facts here so that hosts never synthesize schedule statuses.
// Only a result object proves the executor finished before a concurrent stop.
fn execution_result(
  outcome : Fields,
) -> (ScheduleRunStatus, @protocol.Event?) raise {
  let stop : ScheduleRunStatus? = match (outcome.optional("stop") : String?) {
    Some("cancel") => Some(Stopped)
    Some("timeout") => Some(TimedOut)
    Some("shutdown") => Some(Interrupted)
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
  let status : ScheduleRunStatus = match task {
    { "status": "completed", "result": Object(_), .. } => Succeeded
    { "status": "interrupted", "result": Object(_), .. } => Interrupted
    { "result": Object(_), .. } =>
      Failed(reason.unwrap_or("Scheduled execution failed"))
    _ if stop is Some(cause) => cause
    { "status": "interrupted", .. } => Interrupted
    _ => Failed(reason.unwrap_or("Scheduled execution failed"))
  }
  let failure = match task {
    { "result": { "failure": raw, .. }, .. } => @protocol.parse(raw)
    _ => None
  }
  (status, failure)
}
