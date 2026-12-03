///|
#external
priv type JsVal

///|
extern "js" fn js_parse_json_object(text : String) -> JsVal =
  #| (text) => {
  #|   try {
  #|     const v = JSON.parse(text);
  #|     return (v !== null && typeof v === 'object' && !Array.isArray(v)) ? v : undefined;
  #|   } catch (_) {
  #|     return undefined;
  #|   }
  #| }

///|
extern "js" fn js_is_defined(v : JsVal) -> Bool = "(v) => v !== undefined && v !== null"

///|
extern "js" fn js_is_object(v : JsVal) -> Bool = "(v) => v !== null && typeof v === 'object' && !Array.isArray(v)"

///|
extern "js" fn js_is_array(v : JsVal) -> Bool = "(v) => Array.isArray(v)"

///|
extern "js" fn js_is_true(v : JsVal, k : String) -> Bool = "(v, k) => v[k] === true"

///|
extern "js" fn js_has_string(v : JsVal, k : String) -> Bool = "(v, k) => typeof v[k] === 'string'"

///|
extern "js" fn js_get_string(v : JsVal, k : String) -> String = "(v, k) => v[k]"

///|
extern "js" fn js_has_number(v : JsVal, k : String) -> Bool = "(v, k) => typeof v[k] === 'number'"

///|
extern "js" fn js_get_number(v : JsVal, k : String) -> Double = "(v, k) => v[k]"

///|
extern "js" fn js_get_prop(v : JsVal, k : String) -> JsVal = "(v, k) => v[k]"

///|
extern "js" fn js_arr_len(a : JsVal) -> Int32 = "(a) => a.length | 0"

///|
extern "js" fn js_arr_at(a : JsVal, i : Int32) -> JsVal = "(a, i) => a[i]"

///|
extern "js" fn js_arr_is_string_at(a : JsVal, i : Int32) -> Bool = "(a, i) => typeof a[i] === 'string'"

///|
extern "js" fn js_arr_string_at(a : JsVal, i : Int32) -> String = "(a, i) => a[i]"

///|
extern "js" fn js_arr_is_number_at(a : JsVal, i : Int32) -> Bool = "(a, i) => typeof a[i] === 'number'"

///|
extern "js" fn js_arr_number_at(a : JsVal, i : Int32) -> Double = "(a, i) => a[i]"

///|
extern "js" fn js_obj_keys(v : JsVal) -> JsVal = "(v) => Object.keys(v)"

///|
extern "js" fn js_prop_kind(v : JsVal, k : String) -> Int32 =
  #| (v, k) => {
  #|   const val = v[k];
  #|   if (val === null) return 0;
  #|   if (typeof val === 'boolean') return 1;
  #|   if (typeof val === 'number') return 2;
  #|   if (typeof val === 'string') return 3;
  #|   if (val === undefined) return -1;
  #|   return 4;
  #| }

///|
extern "js" fn js_json_stringify_prop(v : JsVal, k : String) -> String = "(v, k) => JSON.stringify(v[k])"

///|
fn decode_js_metadata(obj : JsVal) -> Map[String, Json] {
  let out : Map[String, Json] = Map([])
  let keys = js_obj_keys(obj)
  let count = js_arr_len(keys)
  for i in 0..<count {
    let key = js_arr_string_at(keys, i)
    match js_prop_kind(obj, key) {
      0 => out[key] = Json::null()
      1 => out[key] = Json::boolean(js_is_true(obj, key))
      2 => out[key] = Json::number(js_get_number(obj, key))
      3 => out[key] = Json::string(js_get_string(obj, key))
      4 => {
        let parsed = @json.parse(js_json_stringify_prop(obj, key)) catch {
          _ => continue
        }
        out[key] = parsed
      }
      _ => ()
    }
  }
  out
}

///|
fn decode_js_session(raw : JsVal) -> @trajectory.TrajectorySession? {
  guard js_is_object(raw) &&
    js_has_string(raw, "session_id") &&
    js_has_string(raw, "title") &&
    js_has_number(raw, "depth") &&
    js_has_number(raw, "started_at_ms") else {
    return None
  }
  let parent_session_id = if js_has_string(raw, "parent_session_id") {
    Some(js_get_string(raw, "parent_session_id"))
  } else {
    None
  }
  let ended_at_ms = if js_has_number(raw, "ended_at_ms") {
    Some(js_get_number(raw, "ended_at_ms").to_int64())
  } else {
    None
  }
  Some({
    session_id: js_get_string(raw, "session_id"),
    parent_session_id,
    title: js_get_string(raw, "title"),
    depth: js_get_number(raw, "depth").to_int(),
    started_at_ms: js_get_number(raw, "started_at_ms").to_int64(),
    ended_at_ms,
  })
}

///|
fn decode_js_span(
  raw : JsVal,
  session_titles : Map[String, String],
) -> @trajectory.TrajectorySpan? {
  guard js_is_object(raw) &&
    js_has_string(raw, "id") &&
    js_has_string(raw, "session_id") &&
    js_has_number(raw, "depth") &&
    js_has_string(raw, "kind") &&
    js_has_string(raw, "status") &&
    js_has_string(raw, "label") &&
    js_has_number(raw, "started_at_ms") else {
    return None
  }
  guard @trajectory.SpanKind::from_tag(js_get_string(raw, "kind")) is Some(kind) else {
    return None
  }
  let session_id = js_get_string(raw, "session_id")
  let title = if js_has_string(raw, "title") {
    js_get_string(raw, "title")
  } else {
    session_titles.get(session_id).unwrap_or("")
  }
  let parent_id = if js_has_string(raw, "parent_id") {
    Some(js_get_string(raw, "parent_id"))
  } else {
    None
  }
  let ended_at_ms = if js_has_number(raw, "ended_at_ms") {
    Some(js_get_number(raw, "ended_at_ms").to_int64())
  } else {
    None
  }
  let parsed_job_id = if js_has_string(raw, "job_id") {
    Some(js_get_string(raw, "job_id"))
  } else {
    None
  }
  let job_ids_val = js_get_prop(raw, "job_ids")
  let job_ids : Array[String] = if js_is_array(job_ids_val) {
    let ids : Array[String] = []
    let len = js_arr_len(job_ids_val)
    for i in 0..<len {
      if js_arr_is_string_at(job_ids_val, i) {
        let id = js_arr_string_at(job_ids_val, i)
        if !ids.contains(id) {
          ids.push(id)
        }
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
  } else {
    match parsed_job_id {
      Some(job) => [job]
      None => []
    }
  }
  let job_id = match parsed_job_id {
    Some(job) => Some(job)
    None => job_ids.get(0)
  }
  let tag = if js_has_string(raw, "tag") {
    @trajectory.MilestoneTag::from_tag(js_get_string(raw, "tag"))
  } else {
    None
  }
  let sequence = if js_has_number(raw, "sequence") {
    Some(js_get_number(raw, "sequence").to_int())
  } else {
    None
  }
  let meta_val = js_get_prop(raw, "metadata")
  let metadata = if js_is_object(meta_val) {
    decode_js_metadata(meta_val)
  } else {
    Map([])
  }
  Some({
    id: js_get_string(raw, "id"),
    parent_id,
    session_id,
    title,
    depth: js_get_number(raw, "depth").to_int(),
    kind,
    status: @trajectory.SpanStatus::from_tag(js_get_string(raw, "status")).unwrap_or(
      Failed,
    ),
    label: js_get_string(raw, "label"),
    started_at_ms: js_get_number(raw, "started_at_ms").to_int64(),
    ended_at_ms,
    job_id,
    job_ids,
    sequence,
    tag,
    metadata,
  })
}

///|
fn decode_js_stats(raw : JsVal) -> @trajectory.TrajectoryStats {
  if !js_is_object(raw) {
    return {
      wall_ms: 0L,
      llm_ms: 0L,
      tool_ms: 0L,
      wait_ms: 0L,
      job_ms: 0L,
      prompt_tokens: 0L,
      completion_tokens: 0L,
      critical_path_ms: 0L,
      critical_path: [],
      span_count: 0,
      turn_count: 0,
      session_count: 0,
    }
  }
  fn num64(key : String) -> Int64 {
    if js_has_number(raw, key) {
      js_get_number(raw, key).to_int64()
    } else {
      0L
    }
  }

  fn num32(key : String) -> Int32 {
    if js_has_number(raw, key) {
      js_get_number(raw, key).to_int()
    } else {
      0
    }
  }

  let path : Array[String] = []
  let cp_val = js_get_prop(raw, "critical_path")
  if js_is_array(cp_val) {
    let len = js_arr_len(cp_val)
    for i in 0..<len {
      if js_arr_is_string_at(cp_val, i) {
        path.push(js_arr_string_at(cp_val, i))
      }
    }
  }
  {
    wall_ms: num64("wall_ms"),
    llm_ms: num64("llm_ms"),
    tool_ms: num64("tool_ms"),
    wait_ms: num64("wait_ms"),
    job_ms: num64("job_ms"),
    prompt_tokens: num64("prompt_tokens"),
    completion_tokens: num64("completion_tokens"),
    critical_path_ms: num64("critical_path_ms"),
    critical_path: path,
    span_count: num32("span_count"),
    turn_count: num32("turn_count"),
    session_count: num32("session_count"),
  }
}

///|
/// Decode a `/api/trajectory/<root>` response using the browser's native
/// `JSON.parse` rather than constructing an intermediate `@json.Json` AST,
/// keeping multi-megabyte trace hydration in tens of milliseconds.
fn decode_trajectory_reply_js(text : String) -> TrajectoryReply? {
  let root = js_parse_json_object(text)
  if !js_is_defined(root) {
    return None
  }
  if js_is_true(root, "unchanged") {
    return Some(Unchanged)
  }
  let cursor = if js_has_string(root, "cursor") {
    Some(js_get_string(root, "cursor"))
  } else {
    None
  }
  let sessions_val = js_get_prop(root, "sessions")
  let spans_val = js_get_prop(root, "spans")
  let stats_val = js_get_prop(root, "stats")
  guard js_has_string(root, "root_session_id") &&
    js_has_number(root, "t0_ms") &&
    js_has_number(root, "t_end_ms") &&
    js_is_array(sessions_val) &&
    js_is_array(spans_val) &&
    js_is_defined(stats_val) else {
    return None
  }
  let sessions : Array[@trajectory.TrajectorySession] = []
  let session_titles : Map[String, String] = Map([])
  let sess_len = js_arr_len(sessions_val)
  for i in 0..<sess_len {
    match decode_js_session(js_arr_at(sessions_val, i)) {
      Some(session) => {
        session_titles[session.session_id] = session.title
        sessions.push(session)
      }
      None => ()
    }
  }
  let spans : Array[@trajectory.TrajectorySpan] = []
  let spans_len = js_arr_len(spans_val)
  for i in 0..<spans_len {
    match decode_js_span(js_arr_at(spans_val, i), session_titles) {
      Some(span) => spans.push(span)
      None => ()
    }
  }
  let trace : @trajectory.Trajectory = {
    root_session_id: js_get_string(root, "root_session_id"),
    t0_ms: js_get_number(root, "t0_ms").to_int64(),
    t_end_ms: js_get_number(root, "t_end_ms").to_int64(),
    live: js_is_true(root, "live"),
    sessions,
    spans,
    stats: decode_js_stats(stats_val),
  }
  let lazy_summary = decode_js_lazy_summary(js_get_prop(root, "lazy_summary"))
  Some(Trace(trace, cursor, lazy_summary))
}

///|
fn decode_js_lazy_summary(raw : JsVal) -> @trajectory.TrajectoryLazySummary? {
  if !js_is_object(raw) {
    return None
  }
  let unloaded_turns : Array[String] = []
  let unloaded_val = js_get_prop(raw, "unloaded_turns")
  if js_is_array(unloaded_val) {
    let n = js_arr_len(unloaded_val)
    for i in 0..<n {
      if js_arr_is_string_at(unloaded_val, i) {
        unloaded_turns.push(js_arr_string_at(unloaded_val, i))
      }
    }
  }
  let failed_count = if js_has_number(raw, "failed_count") {
    js_get_number(raw, "failed_count").to_int()
  } else {
    0
  }
  let waiting_ms = if js_has_number(raw, "waiting_ms") {
    js_get_number(raw, "waiting_ms").to_int64()
  } else {
    0L
  }
  let busy_segments : Array[(Int64, Int64)] = []
  let segs_val = js_get_prop(raw, "busy_segments")
  if js_is_array(segs_val) {
    let n = js_arr_len(segs_val)
    for i in 0..<n {
      let item = js_arr_at(segs_val, i)
      if js_is_array(item) &&
        js_arr_len(item) >= 2 &&
        js_arr_is_number_at(item, 0) &&
        js_arr_is_number_at(item, 1) {
        busy_segments.push(
          (
            js_arr_number_at(item, 0).to_int64(),
            js_arr_number_at(item, 1).to_int64(),
          ),
        )
      }
    }
  }
  let activity_buckets : Array[@trajectory.ActivityBucket] = []
  let buckets_val = js_get_prop(raw, "activity_buckets")
  if js_is_array(buckets_val) {
    let n = js_arr_len(buckets_val)
    for i in 0..<n {
      let item = js_arr_at(buckets_val, i)
      if js_is_array(item) &&
        js_arr_len(item) >= 3 &&
        js_arr_is_number_at(item, 0) &&
        js_arr_is_number_at(item, 1) &&
        js_arr_is_number_at(item, 2) {
        activity_buckets.push({
          llm: js_arr_number_at(item, 0).to_int(),
          tool: js_arr_number_at(item, 1).to_int(),
          failed: js_arr_number_at(item, 2).to_int(),
        })
      }
    }
  }
  let turn_summaries : Map[String, @trajectory.TurnSummaryStats] = Map([])
  let summaries_val = js_get_prop(raw, "turn_summaries")
  if js_is_object(summaries_val) {
    let keys = js_obj_keys(summaries_val)
    let klen = js_arr_len(keys)
    for i in 0..<klen {
      let id = js_arr_string_at(keys, i)
      let arr = js_get_prop(summaries_val, id)
      if js_is_array(arr) &&
        js_arr_len(arr) >= 7 &&
        js_arr_is_number_at(arr, 0) &&
        js_arr_is_number_at(arr, 1) &&
        js_arr_is_number_at(arr, 2) &&
        js_arr_is_number_at(arr, 3) &&
        js_arr_is_number_at(arr, 4) &&
        js_arr_is_number_at(arr, 5) &&
        js_arr_is_number_at(arr, 6) {
        turn_summaries[id] = {
          llm_count: js_arr_number_at(arr, 0).to_int(),
          llm_ms: js_arr_number_at(arr, 1).to_int64(),
          tool_count: js_arr_number_at(arr, 2).to_int(),
          tool_ms: js_arr_number_at(arr, 3).to_int64(),
          failed_count: js_arr_number_at(arr, 4).to_int(),
          failed_ms: js_arr_number_at(arr, 5).to_int64(),
          wait_ms: js_arr_number_at(arr, 6).to_int64(),
        }
      }
    }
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
/// Decode `/api/trajectory/<root>?turn=<turn_id>` using native `JSON.parse`.
fn decode_trajectory_turn_spans_js(
  text : String,
  sessions : Array[@trajectory.TrajectorySession],
) -> (String, Array[@trajectory.TrajectorySpan])? {
  let root = js_parse_json_object(text)
  if !js_is_defined(root) {
    return None
  }
  let spans_val = js_get_prop(root, "spans")
  guard js_has_string(root, "turn_id") && js_is_array(spans_val) else {
    return None
  }
  let session_titles : Map[String, String] = Map([])
  for session in sessions {
    session_titles[session.session_id] = session.title
  }
  let spans : Array[@trajectory.TrajectorySpan] = []
  let len = js_arr_len(spans_val)
  for i in 0..<len {
    if decode_js_span(js_arr_at(spans_val, i), session_titles) is Some(span) {
      spans.push(span)
    }
  }
  Some((js_get_string(root, "turn_id"), spans))
}
