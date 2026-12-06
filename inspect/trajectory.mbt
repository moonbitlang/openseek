// Serving one run's timeline: delegates incremental log parsing, cursor
// fingerprinting, and lazy/subtree response caching to `trajectory_service`.

///|
let trajectory_cache : @trajectory_service.ParsedSessionCache = @trajectory_service.ParsedSessionCache::new()

///|
let built_trajectory_cache : @trajectory_service.TrajectoryCache = @trajectory_service.TrajectoryCache::new()

///|
/// Serve one run's timeline: the root session plus every sub-run it spawned,
/// folded into one waterfall.
async fn trajectory_query_reply(
  catalog : SessionCatalog,
  requested_id : String,
  cursor? : String,
  resolve_root~ : Bool,
  lazy_mode~ : Bool,
  expand~ : Array[String],
  turn_id? : String,
) -> Reply {
  guard valid_session_id(requested_id) else {
    return text_reply(400, "Bad Request", "invalid session id")
  }
  let files = catalog.files()
  let store_root = match files.search_by(file => file.0 == requested_id) {
    Some(index) => files[index].1
    None =>
      return text_reply(404, "Not Found", "no session file for \{requested_id}")
  }
  let by_id : Map[String, String] = Map([])
  let store_ids : Array[String] = []
  for file in files {
    if file.1 == store_root {
      by_id[file.0] = file.2
      store_ids.push(file.0)
    }
  }
  let root_id = if resolve_root {
    @trajectory_service.resolve_root_session_id(
      trajectory_cache, by_id, requested_id,
    )
  } else {
    requested_id
  }
  let mut incomplete = false
  let stamp_pairs : Array[(String, (String, Int64, Int32, Int64))] = []
  let (logs, job_records) = @trajectory_service.collect_run_inputs(
    root_id,
    store_ids,
    id => {
      guard by_id.get(id) is Some(path) else { return None }
      let (cached, stamp_s, nanoseconds, size, failed) = trajectory_cache.load_file(
        path,
      )
      if failed {
        incomplete = true
      }
      stamp_pairs.push((id, (path, stamp_s, nanoseconds, size)))
      for pair in session_job_stamps(path, id) {
        stamp_pairs.push(pair)
      }
      match cached {
        Some(cached) =>
          Some({
            parsed: cached.parsed,
            child_ids: cached.child_ids.filter(cid => by_id.get(cid) is Some(_)),
            job_records: read_session_job_metadata(path, id),
            fallback_title: None,
          })
        None => None
      }
    },
  )
  if stamp_pairs.is_empty() {
    return text_reply(404, "Not Found", "no session file for \{root_id}")
  }
  let token = @trajectory_service.sort_stamp_token(stamp_pairs)
  let cache_key = "\{store_root}|\{root_id}"
  match
    @trajectory_service.serve_trajectory(
      root_id,
      token,
      incomplete~,
      built_trajectory_cache,
      cache_key,
      cursor?,
      lazy_mode~,
      expand~,
      turn_id?,
      now_ms=() => @async.now(),
      () => {
        if logs.is_empty() {
          None
        } else {
          Some((logs, job_records, incomplete))
        }
      },
    ) {
    Served(body) =>
      {
        code: 200,
        reason: "OK",
        content_type: "application/json; charset=utf-8",
        body,
      }
    NotFound(msg) => text_reply(404, "Not Found", msg)
  }
}
