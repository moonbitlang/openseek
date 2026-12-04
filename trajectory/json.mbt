///|
fn is_viewer_metadata_key(key : String) -> Bool {
  match key {
    "brief"
    | "prompt"
    | "role"
    | "task"
    | "timing"
    | "ttfb_ms"
    | "stream_retries"
    | "stream_retry_category"
    | "stream_retry_reason"
    | "failure_category"
    | "slack_ms"
    | "unwaited" => true
    _ => false
  }
}

///|
fn trim_viewer_text(text : String, limit : Int32) -> String {
  if text.length() <= limit {
    text
  } else {
    let prefix = text[:limit - 1].to_owned()
    "\{prefix}…"
  }
}

///|
fn viewer_span_metadata(metadata : Map[String, Json]) -> Map[String, Json] {
  let out : Map[String, Json] = Map([])
  for key, value in metadata {
    if !is_viewer_metadata_key(key) {
      continue
    }
    out[key] = match (key, value) {
      ("brief" | "prompt" | "task", String(text)) =>
        Json::string(trim_viewer_text(text, 200))
      _ => value
    }
  }
  out
}

///|
fn span_to_json(
  span : TrajectorySpan,
  session_titles : Map[String, String]?,
) -> Json {
  let fields : Map[String, Json] = {
    "id": Json(span.id),
    "session_id": Json(span.session_id),
    "depth": Json(span.depth.to_double()),
    "kind": Json(span.kind.tag()),
    "status": Json(span.status.tag()),
    "label": Json(span.label),
    "started_at_ms": Json(span.started_at_ms.to_double()),
  }
  let include_title = match session_titles {
    None => true
    Some(titles) =>
      span.kind is (Run | Turn) ||
      titles.get(span.session_id) != Some(span.title)
  }
  if include_title {
    fields["title"] = Json(span.title)
  }
  let meta = match session_titles {
    None => span.metadata
    Some(_) => viewer_span_metadata(span.metadata)
  }
  if session_titles is None || !meta.is_empty() {
    fields["metadata"] = Json::object(meta)
  }
  if span.parent_id is Some(parent) {
    fields["parent_id"] = Json(parent)
  }
  if span.ended_at_ms is Some(end) {
    fields["ended_at_ms"] = Json(end.to_double())
  }
  if span.job_id is Some(job) {
    fields["job_id"] = Json(job)
  }
  if span.job_ids.length() > 1 ||
    (span.job_ids.length() == 1 && span.job_id is None) {
    fields["job_ids"] = Json([ for job in span.job_ids => Json(job) ])
  }
  if span.sequence is Some(sequence) {
    fields["sequence"] = Json(sequence.to_double())
  }
  if span.tag is Some(tag) {
    fields["tag"] = Json(tag.tag())
  }
  Json::object(fields)
}

///|
/// Encode one span for the wire.
///
/// Absent optional fields are omitted rather than sent as `null`, matching the
/// session log's own convention: a reader tells "no parent" from "parent not
/// written" by the key's presence, and the viewer's decoder treats a missing
/// key as absence.
pub fn TrajectorySpan::to_json(self : TrajectorySpan) -> Json {
  span_to_json(self, None)
}

///|
/// Encode one session lane for the wire.
pub fn TrajectorySession::to_json(self : TrajectorySession) -> Json {
  let fields : Map[String, Json] = {
    "session_id": Json(self.session_id),
    "title": Json(self.title),
    "depth": Json(self.depth.to_double()),
    "started_at_ms": Json(self.started_at_ms.to_double()),
  }
  if self.parent_session_id is Some(parent) {
    fields["parent_session_id"] = Json(parent)
  }
  if self.ended_at_ms is Some(end) {
    fields["ended_at_ms"] = Json(end.to_double())
  }
  Json::object(fields)
}

///|
/// Encode the run totals for the wire.
pub fn TrajectoryStats::to_json(self : TrajectoryStats) -> Json {
  {
    "wall_ms": Json(self.wall_ms.to_double()),
    "llm_ms": Json(self.llm_ms.to_double()),
    "tool_ms": Json(self.tool_ms.to_double()),
    "wait_ms": Json(self.wait_ms.to_double()),
    "job_ms": Json(self.job_ms.to_double()),
    "prompt_tokens": Json(self.prompt_tokens.to_double()),
    "completion_tokens": Json(self.completion_tokens.to_double()),
    "critical_path_ms": Json(self.critical_path_ms.to_double()),
    "critical_path": Json([ for id in self.critical_path => Json(id) ]),
    "span_count": Json(self.span_count.to_double()),
    "turn_count": Json(self.turn_count.to_double()),
    "session_count": Json(self.session_count.to_double()),
  }
}

///|
/// Encode a whole traced run: one JSON document a viewer can render without
/// another request.
pub fn Trajectory::to_json(self : Trajectory) -> Json {
  {
    "schema_version": Json(1.0),
    "root_session_id": Json(self.root_session_id),
    "t0_ms": Json(self.t0_ms.to_double()),
    "t_end_ms": Json(self.t_end_ms.to_double()),
    "live": Json(self.live),
    "sessions": Json([ for session in self.sessions => session.to_json() ]),
    "spans": Json([ for span in self.spans => span.to_json() ]),
    "stats": self.stats.to_json(),
  }
}

///|
fn session_title_map(
  sessions : Array[TrajectorySession],
) -> Map[String, String] {
  let titles : Map[String, String] = Map([])
  for session in sessions {
    titles[session.session_id] = session.title
  }
  titles
}

///|
fn viewer_json_object(
  trace : Trajectory,
  cursor : String?,
  summary : TrajectoryLazySummary?,
) -> Json {
  let session_titles = session_title_map(trace.sessions)
  let fields : Map[String, Json] = {
    "schema_version": Json(1.0),
    "root_session_id": Json(trace.root_session_id),
    "t0_ms": Json(trace.t0_ms.to_double()),
    "t_end_ms": Json(trace.t_end_ms.to_double()),
    "live": Json(trace.live),
    "sessions": Json([ for session in trace.sessions => session.to_json() ]),
    "spans": Json(
      [
        for span in trace.spans => span_to_json(span, Some(session_titles))
      ],
    ),
    "stats": trace.stats.to_json(),
  }
  if cursor is Some(token) {
    fields["cursor"] = Json(token)
  }
  if summary is Some(lazy_summary) {
    let summaries_obj : Map[String, Json] = Map([])
    for id, item in lazy_summary.turn_summaries {
      summaries_obj[id] = Json([
        Json(item.llm_count.to_double()),
        Json(item.llm_ms.to_double()),
        Json(item.tool_count.to_double()),
        Json(item.tool_ms.to_double()),
        Json(item.failed_count.to_double()),
        Json(item.failed_ms.to_double()),
        Json(item.wait_ms.to_double()),
      ])
    }
    fields["lazy_summary"] = {
      "unloaded_turns": Json(
        [
          for id in lazy_summary.unloaded_turns => Json(id)
        ],
      ),
      "failed_count": Json(lazy_summary.failed_count.to_double()),
      "waiting_ms": Json(lazy_summary.waiting_ms.to_double()),
      "busy_segments": Json(
        [
          for seg in lazy_summary.busy_segments => {
            Json([Json(seg.0.to_double()), Json(seg.1.to_double())])
          }
        ],
      ),
      "activity_buckets": Json(
        [
          for bucket in lazy_summary.activity_buckets => {
            Json([
              Json(bucket.llm.to_double()),
              Json(bucket.tool.to_double()),
              Json(bucket.failed.to_double()),
            ])
          }
        ],
      ),
      "turn_summaries": Json::object(summaries_obj),
    }
  }
  Json::object(fields)
}

///|
/// Encode a traced run for the browser waterfall viewer, omitting repeated
/// child-span titles and unrendered tool arguments/text metadata blobs while
/// preserving every field the waterfall and tooltips read.
pub fn Trajectory::to_viewer_json(self : Trajectory, cursor? : String) -> Json {
  viewer_json_object(self, cursor, None)
}

///|
/// Encode a lazily pruned skeleton trajectory together with its precomputed
/// summary aggregates for `/api/trajectory/<id>?lazy=1`.
pub fn Trajectory::to_lazy_viewer_json(
  self : Trajectory,
  summary : TrajectoryLazySummary,
  cursor? : String,
) -> Json {
  viewer_json_object(self, cursor, Some(summary))
}

///|
/// Encode one lazily expanded turn's descendant spans for
/// `/api/trajectory/<id>?turn=<turn_id>`.
pub fn turn_subtree_viewer_json(
  trace : Trajectory,
  turn_id : String,
  spans : Array[TrajectorySpan],
  cursor? : String,
) -> Json {
  let session_titles = session_title_map(trace.sessions)
  let fields : Map[String, Json] = {
    "root_session_id": Json(trace.root_session_id),
    "turn_id": Json(turn_id),
    "spans": Json(
      [
        for span in spans => span_to_json(span, Some(session_titles))
      ],
    ),
  }
  if cursor is Some(token) {
    fields["cursor"] = Json(token)
  }
  Json::object(fields)
}

///|
/// Canonical `/api/sessions` catalog row JSON shared across live HTTP hosts
/// and offline exports.
pub fn session_row_json(
  key~ : String,
  id~ : String,
  root~ : String,
  root_label~ : String,
  run_root? : String,
  is_marker~ : Bool,
  last_active? : Double,
  first_prompt~ : String,
) -> Json {
  let fields : Map[String, Json] = {
    "key": Json::string(key),
    "id": Json::string(id),
    "root": Json::string(root),
    "root_label": Json::string(root_label),
    "is_marker": Json::boolean(is_marker),
    "last_active": match last_active {
      Some(seconds) => Json::number(seconds)
      None => null
    },
    "first_prompt": Json::string(first_prompt),
  }
  if run_root is Some(root_id) && !root_id.is_empty() {
    fields["run_root"] = Json::string(root_id)
  }
  Json::object(fields)
}

///|
/// Canonical `/api/sessions/<key>` JSON envelope shared across live HTTP hosts
/// and offline exports.
pub fn session_envelope_json(events~ : String, byte_length~ : Int32) -> Json {
  {
    "found": true,
    "events": Json::string(events),
    "events_bytes": Json::number(byte_length.to_double()),
  }
}

///|
/// Canonical unchanged `/api/sessions/<key>` polling envelope when
/// `known_bytes` matches the session file's byte size.
pub fn unchanged_session_envelope_json(known_bytes : Int64) -> Json {
  {
    "found": true,
    "unchanged": true,
    "events_bytes": Json::number(known_bytes.to_double()),
  }
}
