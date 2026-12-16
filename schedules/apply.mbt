///|
/// Evaluate one versioned request. The caller serializes operations per owner
/// and commits the returned snapshot together with each reserved execution.
/// Starts describe the plan and execution options. Stops identify individual runs.
pub fn apply(request : Json) -> Json raise {
  let obj : Fields = @json.from_json(request)
  guard obj.timestamp("version") == 1 else {
    fail("unsupported schedule request version")
  }
  let state : SchedulesReply = obj.required("state")
  let now = obj.timestamp("now")
  let starts : Array[Json] = []
  let stops : Array[String] = []
  let change : ScheduleChangeReply = match (obj.required("op") : String) {
    "save" => {
      let payload : ScheduleSavePayload = obj.required("payload")
      save(state, payload, now, () => {
        let id : String = obj.required("new_id")
        guard !id.is_blank() && !state.entries.any(entry => entry.id == id) else {
          fail("expected a fresh schedule ID")
        }
        id
      })
    }
    "action" =>
      action(state, obj.required("payload"), now, id => stops.push(id))
    "tick" => {
      let next = take_due(state, now, entry => {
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
    "recover" => Changed(recover(state, now))
    "finish" => {
      let status : ScheduleRunStatus = obj.required("status")
      guard !(status is Running) else { fail("expected a terminal run status") }
      let failure : Json? = obj.optional("failure")
      match finish(state, obj.required("run_id"), status, now, failure?) {
        Some(next) => Changed(next)
        None => Refused(Missing)
      }
    }
    _ => fail("unknown schedule operation")
  }
  {
    "version": 1,
    "change": change.to_json(),
    "start": Json(starts),
    "stop": Json(stops),
  }
}
