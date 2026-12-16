// Schedule snapshots: required fields reject missing/null/malformed values.
// Optional fields accept missing/null and omit None when encoding.
// Unknown object fields are ignored; unknown enum tags are rejected.

///|
/// Absolute Unix milliseconds or a positive interval in minutes.
#derive(Eq, Debug)
pub(all) enum ScheduleTiming {
  Once(Int64)
  Every(Int32)
}

///|
pub impl ToJson for ScheduleTiming with fn to_json(self) {
  match self {
    Once(at) => { "kind": "once", "at": at.to_double() }
    Every(minutes) => { "kind": "every", "minutes": minutes }
  }
}

///|
pub impl FromJson for ScheduleTiming with fn from_json(json, path) {
  let obj = Fields::decode(json, path, "ScheduleTiming")
  match (obj.required("kind") : String) {
    "once" => Once(obj.uint("at"))
    "every" => {
      let minutes = obj.uint("minutes")
      guard minutes >= 1 && minutes <= 525600 else {
        raise JsonDecodeError((path, "interval must be 1–525600 minutes"))
      }
      Every(minutes.to_int())
    }
    _ => raise JsonDecodeError((path, "unknown schedule timing"))
  }
}

///|
/// Lifecycle of one execution, independent of the next occurrence.
#derive(Eq, Debug)
pub(all) enum ScheduleRunStatus {
  Running
  Succeeded
  Failed(String)
  Stopped
  TimedOut
  Interrupted
}

///|
pub impl ToJson for ScheduleRunStatus with fn to_json(self) {
  match self {
    Running => { "kind": "running" }
    Succeeded => { "kind": "succeeded" }
    Failed(message) => { "kind": "failed", "message": message }
    Stopped => { "kind": "stopped" }
    TimedOut => { "kind": "timed_out" }
    Interrupted => { "kind": "interrupted" }
  }
}

///|
pub impl FromJson for ScheduleRunStatus with fn from_json(json, path) {
  let obj = Fields::decode(json, path, "ScheduleRunStatus")
  match (obj.required("kind") : String) {
    "running" => Running
    "succeeded" => Succeeded
    "failed" => Failed(obj.required("message"))
    "stopped" => Stopped
    "timed_out" => TimedOut
    "interrupted" => Interrupted
    _ => raise JsonDecodeError((path, "unknown schedule run status"))
  }
}

///|
/// Why a due occurrence of a schedule did not launch.
#derive(Eq, Debug)
pub(all) enum ScheduleSkip {
  /// The schedule's previous run had not finished.
  PreviousRunActive
  /// Every execution slot was taken by other runs.
  CapacityFull
  /// The host was late by more than a minute, e.g. after sleep.
  MissedTime
  /// The host could not resolve the working directory.
  WorkspaceUnavailable
}

///|
pub impl ToJson for ScheduleSkip with fn to_json(self) {
  match self {
    PreviousRunActive => "previous_run_active"
    CapacityFull => "capacity_full"
    MissedTime => "missed_time"
    WorkspaceUnavailable => "workspace_unavailable"
  }
}

///|
pub impl FromJson for ScheduleSkip with fn from_json(json, path) {
  match json {
    "previous_run_active" => PreviousRunActive
    "capacity_full" => CapacityFull
    "missed_time" => MissedTime
    "workspace_unavailable" => WorkspaceUnavailable
    _ => raise JsonDecodeError((path, "unknown schedule skip reason"))
  }
}

///|
/// A user request against a saved schedule.
#derive(Eq, Debug)
pub(all) enum ScheduleAction {
  Pause
  Resume
  Run
  Stop
  Delete
}

///|
pub impl ToJson for ScheduleAction with fn to_json(self) {
  match self {
    Pause => "pause"
    Resume => "resume"
    Run => "run"
    Stop => "stop"
    Delete => "delete"
  }
}

///|
pub impl FromJson for ScheduleAction with fn from_json(json, path) {
  match json {
    "pause" => Pause
    "resume" => Resume
    "run" => Run
    "stop" => Stop
    "delete" => Delete
    _ => raise JsonDecodeError((path, "unknown schedule action"))
  }
}

///|
/// Why the host declined a schedule change. Each is a state the user can
/// correct; failures to read or save the store stay on the error channel.
#derive(Eq, Debug)
pub(all) enum ScheduleRefusal {
  /// Another host on this computer owns the schedules.
  ForeignOwner
  /// The schedule was deleted, e.g. from another window.
  Missing
  /// The chosen project is not attached to this host.
  UnattachedProject
  /// A one-time schedule's time has already passed.
  PastTime
  /// A run of this schedule is in progress.
  AlreadyRunning
  /// A Run now request for this schedule is waiting for a slot.
  AlreadyQueued
  /// A schedule cannot be deleted while it runs.
  StopBeforeDelete
}

///|
pub impl ToJson for ScheduleRefusal with fn to_json(self) {
  match self {
    ForeignOwner => "foreign_owner"
    Missing => "missing"
    UnattachedProject => "unattached_project"
    PastTime => "past_time"
    AlreadyRunning => "already_running"
    AlreadyQueued => "already_queued"
    StopBeforeDelete => "stop_before_delete"
  }
}

///|
pub impl FromJson for ScheduleRefusal with fn from_json(json, path) {
  match json {
    "foreign_owner" => ForeignOwner
    "missing" => Missing
    "unattached_project" => UnattachedProject
    "past_time" => PastTime
    "already_running" => AlreadyRunning
    "already_queued" => AlreadyQueued
    "stop_before_delete" => StopBeforeDelete
    _ => raise JsonDecodeError((path, "unknown schedule refusal"))
  }
}

///|
/// The reply to `schedules.save` and `schedules.action`.
#derive(Eq, Debug)
pub(all) enum ScheduleChangeReply {
  Changed(SchedulesReply)
  Refused(ScheduleRefusal)
}

///|
pub impl ToJson for ScheduleChangeReply with fn to_json(self) {
  match self {
    Changed(state) => { "status": "changed", "state": state.to_json() }
    Refused(reason) => { "status": "refused", "reason": reason.to_json() }
  }
}

///|
pub impl FromJson for ScheduleChangeReply with fn from_json(json, path) {
  let obj = Fields::decode(json, path, "ScheduleChangeReply")
  match (obj.required("status") : String) {
    "changed" => Changed(obj.required("state"))
    "refused" => Refused(obj.required("reason"))
    _ => raise JsonDecodeError((path, "unknown schedule change status"))
  }
}

///|
/// The editable fields of a schedule. Hosts resolve the workspace.
#derive(Eq, Debug)
pub(all) struct ScheduleSpec {
  name : String
  workspace : String?
  task : String
  model : String?
  timing : ScheduleTiming
  timeout_minutes : Int32
}

///|
pub impl FromJson for ScheduleSpec with fn from_json(json, path) {
  let obj = Fields::decode(json, path, "ScheduleSpec")
  let name : String = obj.required("name")
  let workspace : String? = obj.optional("workspace")
  let task : String = obj.required("task")
  let model : String? = obj.optional("model")
  let timing : ScheduleTiming = obj.required("timing")
  let timeout_minutes : Int32 = obj.required("timeout_minutes")
  guard !name.is_blank() &&
    (workspace is None || (workspace is Some(value) && !value.is_blank())) &&
    !task.is_blank() &&
    timeout_minutes >= 1 &&
    timeout_minutes <= 1440 else {
    raise JsonDecodeError(
      (
        path, "name, workspace and task are required; timeout must be 1–1440 minutes",
      ),
    )
  }
  { name, workspace, task, model, timing, timeout_minutes, }
}

///|
pub impl ToJson for ScheduleSpec with fn to_json(self) {
  let fields : Map[String, Json] = Map([])
  fields["name"] = Json(self.name)
  if self.workspace is Some(value) {
    fields["workspace"] = Json(value)
  }
  fields["task"] = Json(self.task)
  if self.model is Some(value) {
    fields["model"] = Json(value)
  }
  fields["timing"] = self.timing.to_json()
  fields["timeout_minutes"] = Json(self.timeout_minutes)
  Json(fields)
}

///|
/// Why automatic scheduling was suspended.
#derive(Eq, Debug)
pub(all) enum PauseReason {
  Manual
  InsufficientCredits
}

///|
/// Automatic scheduling is independent of manual requests and run outcomes.
#derive(Eq, Debug)
pub(all) enum ScheduleState {
  Active(next_at~ : Int64)
  Paused(PauseReason)
  Completed
}

///|
pub impl ToJson for ScheduleState with fn to_json(self) {
  match self {
    Active(next_at~) => { "kind": "active", "next_at": next_at.to_double() }
    Paused(reason) =>
      {
        "kind": "paused",
        "reason": match reason {
          Manual => "manual"
          InsufficientCredits => "insufficient_credits"
        },
      }
    Completed => { "kind": "completed" }
  }
}

///|
pub impl FromJson for ScheduleState with fn from_json(json, path) {
  let obj = Fields::decode(json, path, "ScheduleState")
  match (obj.required("kind") : String) {
    "active" => Active(next_at=obj.uint("next_at"))
    "paused" =>
      match (obj.required("reason") : String) {
        "manual" => Paused(Manual)
        "insufficient_credits" => Paused(InsufficientCredits)
        _ => raise JsonDecodeError((path, "unknown pause reason"))
      }
    "completed" => Completed
    _ => raise JsonDecodeError((path, "unknown schedule state"))
  }
}

///|
/// A saved plan and its pending manual request.
#derive(Eq, Debug)
pub(all) struct ScheduleEntry {
  id : String
  spec : ScheduleSpec
  state : ScheduleState
  run_requested : Bool
  // Why the most recent occurrence did not launch, until the next one does.
  skipped : ScheduleSkip?
}

///|
pub impl FromJson for ScheduleEntry with fn from_json(json, path) {
  let obj = Fields::decode(json, path, "ScheduleEntry")
  let id : String = obj.required("id")
  let spec : ScheduleSpec = obj.required("spec")
  let state : ScheduleState = obj.required("state")
  match (spec.timing, state) {
    (Every(_), Completed) =>
      raise JsonDecodeError((path, "an interval cannot be completed"))
    (Once(at), Active(next_at~)) if next_at != at =>
      raise JsonDecodeError((path, "deadline must match the one-time schedule"))
    _ => ()
  }
  let run_requested : Bool = obj.required("run_requested")
  let skipped : ScheduleSkip? = obj.optional("skipped")
  { id, spec, state, run_requested, skipped, }
}

///|
pub impl ToJson for ScheduleEntry with fn to_json(self) {
  let fields : Map[String, Json] = Map([])
  fields["id"] = Json(self.id)
  fields["spec"] = self.spec.to_json()
  fields["state"] = self.state.to_json()
  fields["run_requested"] = Json(self.run_requested)
  if self.skipped is Some(value) {
    fields["skipped"] = value.to_json()
  }
  Json(fields)
}

///|
/// One execution linked to its own session.
#derive(Eq, Debug)
pub(all) struct ScheduleRun {
  id : String
  schedule_id : String
  name : String
  workspace : String
  session : String
  started_at : Int64
  finished_at : Int64?
  status : ScheduleRunStatus
  log_path : String?
}

///|
pub impl FromJson for ScheduleRun with fn from_json(json, path) {
  let obj = Fields::decode(json, path, "ScheduleRun")
  let id : String = obj.required("id")
  let schedule_id : String = obj.required("schedule_id")
  let name : String = obj.required("name")
  let workspace : String = obj.required("workspace")
  let session : String = obj.required("session")
  let started_at : Int64 = obj.uint("started_at")
  let finished_at : Int64? = obj.optional_timestamp("finished_at")
  let status : ScheduleRunStatus = obj.required("status")
  let log_path : String? = obj.optional("log_path")
  {
    id,
    schedule_id,
    name,
    workspace,
    session,
    started_at,
    finished_at,
    status,
    log_path,
  }
}

///|
pub impl ToJson for ScheduleRun with fn to_json(self) {
  let fields : Map[String, Json] = Map([])
  fields["id"] = Json(self.id)
  fields["schedule_id"] = Json(self.schedule_id)
  fields["name"] = Json(self.name)
  fields["workspace"] = Json(self.workspace)
  fields["session"] = Json(self.session)
  fields["started_at"] = Json(self.started_at.to_double())
  if self.finished_at is Some(value) {
    fields["finished_at"] = Json(value.to_double())
  }
  fields["status"] = self.status.to_json()
  if self.log_path is Some(path) {
    fields["log_path"] = Json(path)
  }
  Json(fields)
}

///|
/// Plans and execution records belonging to one owner.
#derive(Eq, Debug)
pub(all) struct SchedulesReply {
  entries : Array[ScheduleEntry]
  runs : Array[ScheduleRun]
}

///|
pub impl FromJson for SchedulesReply with fn from_json(json, path) {
  let obj = Fields::decode(json, path, "SchedulesReply")
  let entries : Array[ScheduleEntry] = obj.required("entries")
  let runs : Array[ScheduleRun] = obj.required("runs")
  guard Set::from_iter(entries.iter().map(entry => entry.id)).length() ==
    entries.length() else {
    raise JsonDecodeError((path.add_key("entries"), "duplicate schedule ID"))
  }
  guard Set::from_iter(runs.iter().map(run => run.id)).length() == runs.length() else {
    raise JsonDecodeError((path.add_key("runs"), "duplicate run ID"))
  }
  { entries, runs, }
}

///|
pub impl ToJson for SchedulesReply with fn to_json(self) {
  { "entries": Json(self.entries), "runs": Json(self.runs) }
}

///|
/// Create a schedule or edit one by ID.
#derive(Eq, Debug)
pub(all) struct ScheduleSavePayload {
  id : String?
  spec : ScheduleSpec
  run_now : Bool
}

///|
pub impl FromJson for ScheduleSavePayload with fn from_json(json, path) {
  let obj = Fields::decode(json, path, "ScheduleSavePayload")
  let id : String? = obj.optional("id")
  let spec : ScheduleSpec = obj.required("spec")
  let run_now : Bool = obj.required("run_now")
  { id, spec, run_now, }
}

///|
pub impl ToJson for ScheduleSavePayload with fn to_json(self) {
  let fields : Map[String, Json] = Map([])
  if self.id is Some(value) {
    fields["id"] = Json(value)
  }
  fields["spec"] = self.spec.to_json()
  fields["run_now"] = Json(self.run_now)
  Json(fields)
}

///|
/// The target and action for a schedule change.
#derive(Eq, Debug)
pub(all) struct ScheduleActionPayload {
  id : String
  action : ScheduleAction
}

///|
pub impl FromJson for ScheduleActionPayload with fn from_json(json, path) {
  let obj = Fields::decode(json, path, "ScheduleActionPayload")
  let id : String = obj.required("id")
  let action : ScheduleAction = obj.required("action")
  { id, action, }
}

///|
pub impl ToJson for ScheduleActionPayload with fn to_json(self) {
  { "id": Json(self.id), "action": self.action.to_json() }
}

///|
pub extend ScheduleTiming with ToJson::{to_json}

///|
pub extend ScheduleRunStatus with ToJson::{to_json}

///|
pub extend ScheduleSpec with ToJson::{to_json}

///|
pub extend ScheduleState with ToJson::{to_json}

///|
pub extend ScheduleEntry with ToJson::{to_json}

///|
pub extend ScheduleRun with ToJson::{to_json}

///|
pub extend SchedulesReply with ToJson::{to_json}

///|
pub extend ScheduleSavePayload with ToJson::{to_json}

///|
pub extend ScheduleActionPayload with ToJson::{to_json}

///|
pub extend ScheduleSkip with ToJson::{to_json}

///|
pub extend ScheduleAction with ToJson::{to_json}

///|
pub extend ScheduleRefusal with ToJson::{to_json}

///|
pub extend ScheduleChangeReply with ToJson::{to_json}
