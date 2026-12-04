// Both hosts retain the script's PTC calls in the mbtx result. After
// handoff, job_output and the live job record carry later snapshots of
// that same trace, identified by the parent job ID.

///|
fn script_run(session : String, id : String, title : String) -> Run {
  {
    session,
    id,
    title: Some(title),
    parent_running: false,
    first_child: 0,
    child_count: 0,
    closed: false,
    rows: [],
  }
}

///|
fn Run::put_child(
  self : Run,
  child : String,
  kind : String,
  label : String,
  info? : @wire.SubagentInfo,
  job? : @wire.JobRecord,
) -> Run {
  guard @wire.split_child_session_id(child) is Some((parent, ordinal)) &&
    parent == self.session else {
    return self
  }
  let rows = self.rows.copy()
  let index = rows.search_by(row => row.child == child)
  let row : Row = index.map_or_else(
    () => {
      child,
      ordinal,
      kind,
      label,
      phase: None,
      status: Some("unresolved"),
      steps: 0,
      tokens: 0,
      cost_usd: None,
      unaccounted: None,
      started_at: None,
      finished_at: None,
    },
    i => rows[i],
  )
  let row = match info {
    Some(info) => {
      let status = match info.outcome {
        Some(outcome) =>
          match outcome.to_json() {
            { "kind": String(kind), .. } => Some(kind)
            _ => row.status
          }
        None if job is Some(job) && job.state.is_terminal() =>
          Some("interrupted")
        None if job is Some(_) && row.status == Some("unresolved") => None
        None => row.status
      }
      let row = { ..row, status, kind: info.kind, label: info.label, }
      match info.usage {
        Some(
          Known(
            steps~,
            prompt_tokens~,
            completion_tokens~,
            cost_usd~,
            unaccounted~,
            ..
          ),
        ) =>
          {
            ..row,
            steps: steps.unwrap_or(0),
            tokens: prompt_tokens + completion_tokens,
            cost_usd,
            unaccounted,
          }
        Some(Unavailable(reason)) => { ..row, unaccounted: Some(reason), }
        None => row
      }
    }
    None => row
  }
  let row = match job {
    Some(job) =>
      {
        ..row,
        started_at: Some(job.started_at_ms.to_double()),
        finished_at: job.finished_at_ms.map(ms => ms.to_double()),
      }
    None => row
  }
  match index {
    Some(i) => rows[i] = row
    None => rows.push(row)
  }
  { ..self, rows, }
}

///|
fn Run::with_trace(self : Run, calls : Array[Json]) -> Run {
  for call in calls; run = self {
    match call {
      {
        "name": "subagent",
        "arguments": { "kind": String(kind), .. } as args,
        "result": { "data": { "session": String(child), .. }, .. },
        ..
      } => {
        let label = match args {
          { "label": String(label), .. } => label
          _ => ""
        }
        continue run.put_child(child, kind, label)
      }
      {
        "name": "job_output",
        "result": { "data": { "subagent": raw, .. }, .. },
        ..
      } => {
        let info : @wire.SubagentInfo = @json.from_json(raw) catch {
          _ => continue run
        }
        // A script may inspect unrelated jobs. Only its own launches belong here.
        guard run.rows.any(row => row.child == info.session) else {
          continue run
        }
        continue run.put_child(info.session, info.kind, info.label, info~)
      }
      _ => continue run
    }
  } nobreak {
    run
  }
}

///|
/// Rebuild script runs from the complete parent transcript. An inline mbtx
/// result ends its program. A background handoff and a partial output read
/// do not: its completion notice (or live job state) settles it.
pub fn from_history(
  session : String,
  events : Array[@protocol.SessionEvent],
) -> Array[Run] {
  let names : Map[String, String] = Map([])
  let runs : Map[String, Run] = Map([])
  let ended : Set[String] = Set([])
  for event in events {
    match event.item {
      Assistant(message) =>
        for call in message.tool_calls.unwrap_or([]) {
          guard call.name == "mbtx" else { continue }
          let args = @json.parse(call.arguments) catch { _ => continue }
          match args {
            { "filename": String(name), .. } => names[call.id] = name
            { "description": String(name), .. } => names[call.id] = name
            _ => ()
          }
        }
      ToolResult(result) if result.tool_name == "mbtx" ||
        result.tool_name == "job_output" => {
        guard result.data is Some({ "ptc_calls": Array(calls), .. } as trace) else {
          continue
        }
        let (key, inline) = match trace {
          { "ptc_job_id": String(job), .. } => (job, false)
          _ => (result.tool_call_id, true)
        }
        let run = runs
          .get(key)
          .unwrap_or_else(() => {
            script_run(
              session,
              key,
              names.get(result.tool_call_id).unwrap_or(key),
            )
          })
        runs[key] = { ..run.with_trace(calls), closed: inline, }
      }
      RuntimeNotice(notice) =>
        if notice.content.strip_prefix("background job ") is Some(rest) &&
          rest.split_once(" finished (") is Some((job, _)) {
          ended.insert(job.to_owned())
        }
      _ => ()
    }
  }
  [
    for key, run in runs if !run.rows.is_empty() => {
      { ..run, closed: run.closed || ended.contains(key), }
    }
  ]
}

///|
/// Snapshot traces link the script job to its children. A child can appear
/// before the script is handed off, when only its generation and program ID
/// identify the running group.
pub fn with_jobs(
  session : String,
  history : Array[Run],
  jobs : Array[@protocol.JobView],
) -> Array[Run] {
  let runs : Map[String, Run] = Map([])
  for run in history {
    runs[run.id] = run
  }
  for view in jobs {
    let job = view.job
    guard job.subagent is None else { continue }
    let run = match job.data {
      Some({ "ptc_calls": Array(calls), .. }) =>
        runs
        .get(job.id)
        .unwrap_or_else(() => {
          script_run(session, job.id, job.description.unwrap_or(job.id))
        })
        .with_trace(calls)
      _ =>
        match runs.get(job.id) {
          Some(run) => run
          None => continue
        }
    }
    runs[job.id] = {
      ..run,
      closed: run.closed || job.state.is_terminal(),
      parent_running: !job.state.is_terminal(),
    }
  }
  let owners : Map[String, String] = Map([])
  for key, run in runs {
    for row in run.rows {
      owners[row.child] = key
    }
  }
  let programs : Map[(String, String), String] = Map([])
  for view in jobs {
    if view.job.subagent
      is Some({ launch: Script(program~, ..), session: child, .. }) &&
      owners.get(child) is Some(key) {
      programs[(view.job.generation, program)] = key
    }
  }
  for view in jobs {
    let job = view.job
    guard job.subagent is Some({ launch: Script(program~, ..), .. } as info) &&
      @wire.split_child_session_id(info.session) is Some((parent, _)) &&
      session == parent else {
      continue
    }
    let key = programs
      .get((job.generation, program))
      .unwrap_or("\{job.generation}/\{program}")
    let run = runs
      .get(key)
      .unwrap_or_else(() => script_run(session, key, program))
    runs[key] = run.put_child(info.session, info.kind, info.label, info~, job~)
  }
  [
    for _, run in runs if !run.rows.is_empty() => run
  ]
}
