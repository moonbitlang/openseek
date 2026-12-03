///|
/// Parsed `/api/*` request route shared between CLI `inspect` and OpenSeek
/// Desktop's loopback trajectory HTTP server.
pub(all) enum TrajectoryRoute {
  Sessions
  Trajectory(
    id~ : String,
    cursor~ : String?,
    resolve_root~ : Bool,
    lazy_mode~ : Bool,
    expand~ : Array[String],
    turn_id~ : String?,
  )
  SessionJob(
    key~ : String,
    job_id~ : String,
    start_hint~ : Int64?,
    cursor~ : Int64?,
    max_bytes~ : Int32,
  )
  SessionFile(key~ : String, name~ : String)
  SessionEnvelope(key~ : String, known_bytes~ : Int64?)
  Unknown(path~ : String)
}

///|
/// Split a request target into `(path, raw_query)`.
pub fn split_http_path_query(raw_path : String) -> (String, String) {
  match raw_path.split_once("?") {
    Some((path, query)) => (path.to_owned(), query.to_owned())
    None => (raw_path, "")
  }
}

///|
/// Look up query parameter `name` in `query` (or `raw_path` containing `?`),
/// percent-decoding escapes lossily while keeping literal `+` characters intact.
pub fn query_param(query : String, name : String) -> String? {
  let raw_query = match query.split_once("?") {
    Some((_, q)) => q
    None => query
  }
  for pair in raw_query.split("&") {
    match pair.split_once("=") {
      Some((key, value)) if key == name =>
        return Some(@percent.decode_lossy(value))
      _ => ()
    }
  }
  None
}

///|
/// Parse a non-negative `Int64` query parameter (`None` when absent, negative, or
/// overflowing/malformed).
pub fn parse_non_negative_int64(query : String, name : String) -> Int64? {
  guard query_param(query, name) is Some(text) else { return None }
  let value = @string.parse_int64(text) catch { _ => return None }
  if value < 0L {
    None
  } else {
    Some(value)
  }
}

///|
/// Parse a positive `Int32` query parameter (`None` when absent, non-positive,
/// or malformed).
pub fn parse_positive_int32(query : String, name : String) -> Int32? {
  guard query_param(query, name) is Some(text) else { return None }
  let value = @string.parse_int(text) catch { _ => return None }
  if value <= 0 {
    None
  } else {
    Some(value)
  }
}

///|
/// Resolve a job-output paging offset, preferring `cursor` and falling back to
/// the legacy `offset` alias.
pub fn job_cursor_param(query : String) -> Int64? {
  match parse_non_negative_int64(query, "cursor") {
    Some(value) => Some(value)
    None => parse_non_negative_int64(query, "offset")
  }
}

///|
/// Split a comma-separated `?expand=t1,t2` query value into non-empty turn ids.
pub fn parse_expand_param(query : String) -> Array[String] {
  match query_param(query, "expand") {
    Some(raw) if !raw.is_empty() =>
      raw
      .split(",")
      .filter(item => !item.is_empty())
      .map(item => item.to_owned())
      .collect()
    _ => []
  }
}

///|
/// Parse `/api/desktop/open_job?session=<s>&job=<j>&start=<ms>` parameters.
pub fn parse_open_job_query(raw_path : String) -> (String, String, Int64?) {
  let (_, query) = split_http_path_query(raw_path)
  (
    query_param(query, "session").unwrap_or(""),
    query_param(query, "job").unwrap_or(""),
    parse_non_negative_int64(query, "start"),
  )
}

///|
/// Parse one shared `/api/*` request target into a structured `TrajectoryRoute`.
/// Path segments use `@percent.decode_lossy` so URL-reserved escapes decode
/// cleanly while literal `+` stays intact.
pub fn parse_api_route(raw_path : String) -> TrajectoryRoute {
  let (path, query) = split_http_path_query(raw_path)
  if path == "/api/sessions" {
    return Sessions
  }
  if path.strip_prefix("/api/trajectory/") is Some(raw_id) {
    return Trajectory(
      id=@percent.decode_lossy(raw_id),
      cursor=query_param(query, "cursor"),
      resolve_root=query_param(query, "resolve_root") is Some("1"),
      lazy_mode=query_param(query, "lazy") is Some("1"),
      expand=parse_expand_param(query),
      turn_id=query_param(query, "turn"),
    )
  }
  if path.strip_prefix("/api/sessions/") is Some(rest) {
    match rest.split_once("/") {
      None =>
        return SessionEnvelope(
          key=@percent.decode_lossy(rest),
          known_bytes=parse_non_negative_int64(query, "known_bytes"),
        )
      Some((raw_key, raw_tail)) => {
        let key = @percent.decode_lossy(raw_key)
        let tail = @percent.decode_lossy(raw_tail)
        match tail.strip_prefix("jobs/") {
          Some(job_id) =>
            return SessionJob(
              key~,
              job_id=job_id.to_owned(),
              start_hint=parse_non_negative_int64(query, "start"),
              cursor=job_cursor_param(query),
              max_bytes=parse_positive_int32(query, "max_bytes").unwrap_or(
                MaxJobOutputBytes,
              ),
            )
          None => return SessionFile(key~, name=tail)
        }
      }
    }
  }
  Unknown(path~)
}
