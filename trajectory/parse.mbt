///|
/// A trace document that does not match the encoding `to_json` writes.
pub suberror TrajectoryParseError

///|
/// Read one trace document back into typed spans.
///
/// The only producer of this shape is `Trajectory::to_json`, so the decoder is
/// strict about the fields that must exist and tolerant about the ones that may
/// be absent (no parent, no end, no job, no tag). A span whose `kind` this build
/// does not know is skipped rather than failing the whole view: a newer server
/// must not be able to make an older viewer show nothing.
pub fn parse_trajectory(json : Json) -> Trajectory raise TrajectoryParseError {
  let live = match json {
    { "live": True, .. } => true
    _ => false
  }
  guard json
    is {
      "root_session_id": String(root_session_id),
      "t0_ms": Number(t0, ..),
      "t_end_ms": Number(t_end, ..),
      "sessions": Array(sessions),
      "spans": Array(spans),
      "stats": stats,
      ..
    } else {
    raise TrajectoryParseError
  }
  let parsed_sessions : Array[TrajectorySession] = []
  let session_titles : Map[String, String] = Map([])
  for session in sessions {
    match parse_session(session) {
      Some(session) => {
        session_titles[session.session_id] = session.title
        parsed_sessions.push(session)
      }
      None => ()
    }
  }
  let parsed_spans : Array[TrajectorySpan] = []
  for span in spans {
    match parse_span(span, session_titles) {
      Some(span) => parsed_spans.push(span)
      None => ()
    }
  }
  {
    root_session_id,
    t0_ms: t0.to_int64(),
    t_end_ms: t_end.to_int64(),
    live,
    sessions: parsed_sessions,
    spans: parsed_spans,
    stats: parse_stats(stats),
  }
}

///|
fn parse_span(
  json : Json,
  session_titles : Map[String, String],
) -> TrajectorySpan? {
  guard json
    is {
      "id": String(id),
      "session_id": String(session_id),
      "depth": Number(depth, ..),
      "kind": String(kind),
      "status": String(status),
      "label": String(label),
      "started_at_ms": Number(started_at_ms, ..),
      ..
    } else {
    return None
  }
  let title = match json {
    { "title": String(value), .. } => value
    _ => session_titles.get(session_id).unwrap_or("")
  }
  guard SpanKind::from_tag(kind) is Some(kind) else { return None }
  let parent_id = match json {
    { "parent_id": String(parent), .. } => Some(parent)
    _ => None
  }
  let ended_at_ms = match json {
    { "ended_at_ms": Number(end, ..), .. } => Some(end.to_int64())
    _ => None
  }
  let parsed_job_id = match json {
    { "job_id": String(job), .. } => Some(job)
    _ => None
  }
  let job_ids : Array[String] = match json {
    { "job_ids": Array(items), .. } => {
      let ids : Array[String] = []
      for item in items {
        if item is String(id) && !ids.contains(id) {
          ids.push(id)
        }
      }
      if ids.is_empty() {
        match parsed_job_id {
          Some(job) => [job]
          None => []
        }
      } else {
        ids
      }
    }
    _ =>
      match parsed_job_id {
        Some(job) => [job]
        None => []
      }
  }
  let job_id = match parsed_job_id {
    Some(job) => Some(job)
    None => job_ids.get(0)
  }
  let tag = match json {
    { "tag": String(tag), .. } => MilestoneTag::from_tag(tag)
    _ => None
  }
  let sequence = match json {
    { "sequence": Number(value, ..), .. } => Some(value.to_int())
    _ => None
  }
  let metadata = match json {
    { "metadata": Object(fields), .. } => fields
    _ => Map([])
  }
  Some({
    id,
    parent_id,
    session_id,
    title,
    depth: depth.to_int(),
    kind,
    status: SpanStatus::from_tag(status).unwrap_or(Failed),
    label,
    started_at_ms: started_at_ms.to_int64(),
    ended_at_ms,
    job_id,
    job_ids,
    sequence,
    tag,
    metadata,
  })
}

///|
fn parse_session(json : Json) -> TrajectorySession? {
  guard json
    is {
      "session_id": String(session_id),
      "title": String(title),
      "depth": Number(depth, ..),
      "started_at_ms": Number(started_at_ms, ..),
      ..
    } else {
    return None
  }
  let parent_session_id = match json {
    { "parent_session_id": String(parent), .. } => Some(parent)
    _ => None
  }
  let ended_at_ms = match json {
    { "ended_at_ms": Number(end, ..), .. } => Some(end.to_int64())
    _ => None
  }
  Some({
    session_id,
    parent_session_id,
    title,
    depth: depth.to_int(),
    started_at_ms: started_at_ms.to_int64(),
    ended_at_ms,
  })
}

///|
fn parse_stats(json : Json) -> TrajectoryStats {
  fn number(json : Json, key : String) -> Double {
    match json {
      Object(fields) =>
        match fields.get(key) {
          Some(Number(value, ..)) => value
          _ => 0.0
        }
      _ => 0.0
    }
  }

  fn int64_of(json : Json, key : String) -> Int64 {
    number(json, key).to_int64()
  }

  fn int32_of(json : Json, key : String) -> Int32 {
    number(json, key).to_int()
  }

  let path : Array[String] = match json {
    { "critical_path": Array(items), .. } => {
      let ids : Array[String] = []
      for item in items {
        if item is String(id) {
          ids.push(id)
        }
      }
      ids
    }
    _ => []
  }
  {
    wall_ms: int64_of(json, "wall_ms"),
    llm_ms: int64_of(json, "llm_ms"),
    tool_ms: int64_of(json, "tool_ms"),
    wait_ms: int64_of(json, "wait_ms"),
    job_ms: int64_of(json, "job_ms"),
    prompt_tokens: int64_of(json, "prompt_tokens"),
    completion_tokens: int64_of(json, "completion_tokens"),
    critical_path_ms: int64_of(json, "critical_path_ms"),
    critical_path: path,
    span_count: int32_of(json, "span_count"),
    turn_count: int32_of(json, "turn_count"),
    session_count: int32_of(json, "session_count"),
  }
}

///|
/// Decode the optional `lazy_summary` block emitted by `to_lazy_viewer_json`.
pub fn parse_lazy_summary(json : Json) -> TrajectoryLazySummary? {
  guard json is { "lazy_summary": Object(raw), .. } else { return None }
  let unloaded_turns : Array[String] = match raw.get("unloaded_turns") {
    Some(Array(items)) => {
      let out : Array[String] = []
      for item in items {
        if item is String(id) {
          out.push(id)
        }
      }
      out
    }
    _ => []
  }
  let failed_count = match raw.get("failed_count") {
    Some(Number(n, ..)) => n.to_int()
    _ => 0
  }
  let waiting_ms = match raw.get("waiting_ms") {
    Some(Number(n, ..)) => n.to_int64()
    _ => 0L
  }
  let busy_segments : Array[(Int64, Int64)] = match raw.get("busy_segments") {
    Some(Array(items)) => {
      let segs : Array[(Int64, Int64)] = []
      for item in items {
        if item is [Number(s, ..), Number(e, ..)] {
          segs.push((s.to_int64(), e.to_int64()))
        }
      }
      segs
    }
    _ => []
  }
  let activity_buckets : Array[ActivityBucket] = match
    raw.get("activity_buckets") {
    Some(Array(items)) => {
      let buckets : Array[ActivityBucket] = []
      for item in items {
        if item is [Number(llm, ..), Number(tool, ..), Number(failed, ..)] {
          buckets.push({
            llm: llm.to_int(),
            tool: tool.to_int(),
            failed: failed.to_int(),
          })
        }
      }
      buckets
    }
    _ => []
  }
  let turn_summaries : Map[String, TurnSummaryStats] = Map([])
  match raw.get("turn_summaries") {
    Some(Object(entries)) =>
      for id, item in entries {
        if item
          is [
            Number(lc, ..),
            Number(lm, ..),
            Number(tc, ..),
            Number(tm, ..),
            Number(fc, ..),
            Number(fm, ..),
            Number(wm, ..),
          ] {
          turn_summaries[id] = {
            llm_count: lc.to_int(),
            llm_ms: lm.to_int64(),
            tool_count: tc.to_int(),
            tool_ms: tm.to_int64(),
            failed_count: fc.to_int(),
            failed_ms: fm.to_int64(),
            wait_ms: wm.to_int64(),
          }
        }
      }
    _ => ()
  }
  Some({
    unloaded_turns,
    failed_count,
    waiting_ms,
    busy_segments,
    activity_buckets,
    turn_summaries,
  })
}

///|
/// Decode the `(turn_id, spans)` reply produced by `turn_subtree_viewer_json`,
/// filling missing child titles from `sessions`.
pub fn parse_turn_subtree_spans(
  json : Json,
  sessions : Array[TrajectorySession],
) -> (String, Array[TrajectorySpan])? {
  guard json is { "turn_id": String(turn_id), "spans": Array(raw_spans), .. } else {
    return None
  }
  let session_titles : Map[String, String] = Map([])
  for session in sessions {
    session_titles[session.session_id] = session.title
  }
  let spans : Array[TrajectorySpan] = []
  for raw in raw_spans {
    if parse_span(raw, session_titles) is Some(span) {
      spans.push(span)
    }
  }
  Some((turn_id, spans))
}
