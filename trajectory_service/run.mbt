///|
/// Cached built trajectory paired with memoized full and lazy viewer JSON bodies.
pub struct TrajectoryEntry {
  token : String
  trace : @trajectory.Trajectory
  mut full_body : String?
  mut lazy_key : String
  mut lazy_body : String?
  mut last_used : Int64
}

///|
/// Construct an uncached transient `TrajectoryEntry` (for incomplete reads
/// that should not enter the shared LRU cache).
pub fn TrajectoryEntry::ephemeral(
  token : String,
  trace : @trajectory.Trajectory,
) -> TrajectoryEntry {
  {
    token,
    trace,
    full_body: None,
    lazy_key: "",
    lazy_body: None,
    last_used: 0L,
  }
}

///|
/// Return the folded `@trajectory.Trajectory` held by this entry.
pub fn TrajectoryEntry::trace(self : TrajectoryEntry) -> @trajectory.Trajectory {
  self.trace
}

///|
/// Bounded LRU cache of built `Trajectory` models keyed by run identifier.
pub(all) struct TrajectoryCache {
  entries : Map[String, TrajectoryEntry]
  mut clock : Int64
  max_entries : Int32
}

///|
/// Create a `TrajectoryCache` holding up to `max_entries` runs (at least 1).
pub fn TrajectoryCache::new(max_entries~ : Int32 = 16) -> TrajectoryCache {
  let limit = if max_entries < 1 { 1 } else { max_entries }
  { entries: Map([]), clock: 0L, max_entries: limit, }
}

///|
fn TrajectoryCache::next_tick(self : TrajectoryCache) -> Int64 {
  self.clock = self.clock + 1L
  self.clock
}

///|
fn TrajectoryCache::evict_if_full(self : TrajectoryCache) -> Unit {
  guard self.entries.length() >= self.max_entries else { return }
  let items : Array[(String, Int64)] = [
    for key, item in self.entries => (key, item.last_used)
  ]
  items.sort_by((a, b) => a.1.compare(b.1))
  let excess = items.length() - self.max_entries + 1
  let drop_count = (items.length() / 2).max(excess)
  for i in 0..<drop_count {
    self.entries.remove(items[i].0)
  }
}

///|
/// Return a cached `TrajectoryEntry` when `token` matches its stored cursor.
pub fn TrajectoryCache::get(
  self : TrajectoryCache,
  key : String,
  token : String,
) -> TrajectoryEntry? {
  match self.entries.get(key) {
    Some(entry) if entry.token == token => {
      entry.last_used = self.next_tick()
      Some(entry)
    }
    _ => None
  }
}

///|
/// Insert or replace `key` with a freshly built `Trajectory` for `token`.
pub fn TrajectoryCache::put(
  self : TrajectoryCache,
  key : String,
  token : String,
  trace : @trajectory.Trajectory,
) -> TrajectoryEntry {
  self.evict_if_full()
  let entry : TrajectoryEntry = {
    token,
    trace,
    full_body: None,
    lazy_key: "",
    lazy_body: None,
    last_used: self.next_tick(),
  }
  self.entries[key] = entry
  entry
}

///|
/// Serialize `/api/trajectory/<id>` viewer JSON (`full` or `?lazy=1&expand=`),
/// memoizing `full_body` unconditionally (open span widths are resolved
/// client-side) and memoizing `lazy_body` only for non-live runs because
/// `lazy_summary` bakes `now_ms`-dependent buckets and waiting/busy rollups.
pub fn TrajectoryEntry::viewer_json(
  self : TrajectoryEntry,
  cursor~ : String,
  lazy_mode~ : Bool = false,
  expand~ : Array[String] = [],
  now_ms~ : Int64,
) -> String {
  if !lazy_mode {
    match self.full_body {
      Some(body) => return body
      None => {
        let body = self.trace.to_viewer_json(cursor~).stringify()
        self.full_body = Some(body)
        return body
      }
    }
  }
  let expand_key = expand.join(",")
  if !self.trace.live &&
    self.lazy_body is Some(body) &&
    self.lazy_key == expand_key {
    return body
  }
  let body = match
    @trajectory.prune_trajectory_for_initial_view(
      self.trace,
      now_ms~,
      extra_expanded=expand,
    ) {
    (pruned, Some(summary)) =>
      pruned.to_lazy_viewer_json(summary, cursor~).stringify()
    (_, None) =>
      match self.full_body {
        Some(full) => full
        None => {
          let full = self.trace.to_viewer_json(cursor~).stringify()
          self.full_body = Some(full)
          full
        }
      }
  }
  if !self.trace.live {
    self.lazy_key = expand_key
    self.lazy_body = Some(body)
  }
  body
}

///|
/// Slice one folded turn's descendants for `/api/trajectory/<id>?turn=<id>`.
pub fn TrajectoryEntry::turn_json(
  self : TrajectoryEntry,
  turn_id : String,
  cursor~ : String,
) -> String? {
  match @trajectory.extract_turn_subtree(self.trace, turn_id) {
    Some(spans) =>
      Some(
        @trajectory.turn_subtree_viewer_json(
          self.trace,
          turn_id,
          spans,
          cursor~,
        ).stringify(),
      )
    None => None
  }
}

///|
/// Parsed session payload returned by a host loader during shared BFS run
/// assembly.
pub(all) struct LoadedSession {
  parsed : @session_log.ParsedLog
  child_ids : Array[String]
  job_records : Array[@trajectory.JobMetadata]
  fallback_title : String?
}

///|
/// Traverse a run's session tree via BFS starting from `root_id` and
/// legacy `-sr-N` `seed_ids`, assembling parsed session logs (with uniform
/// `first_prompt_of`-derived lane titles) and job metadata in deterministic
/// order across all hosts.
pub async fn collect_run_inputs(
  root_id : String,
  seed_ids : Array[String],
  load_session : async (String) -> LoadedSession?,
) -> (Array[@trajectory.ParsedSessionLog], Array[@trajectory.JobMetadata]) {
  let visited : Map[String, Bool] = Map([(root_id, true)])
  let queue : Array[String] = [root_id]
  for candidate in seed_ids {
    if visited.get(candidate) is None &&
      @trajectory.belongs_to_run(root_id, candidate) {
      visited[candidate] = true
      queue.push(candidate)
    }
  }
  let logs : Array[@trajectory.ParsedSessionLog] = []
  let job_records : Array[@trajectory.JobMetadata] = []
  let mut head = 0
  while head < queue.length() {
    let id = queue[head]
    head += 1
    guard load_session(id) is Some(loaded) else { continue }
    let prompt_title = @trajectory.lane_title(
      first_prompt_of(loaded.parsed.events),
    )
    let title = if !prompt_title.is_empty() {
      Some(prompt_title)
    } else {
      match loaded.fallback_title {
        Some(fallback) if !fallback.is_empty() =>
          Some(@trajectory.lane_title(fallback))
        _ => None
      }
    }
    logs.push({ id, events: loaded.parsed.events, title, })
    for job in loaded.job_records {
      job_records.push(job)
    }
    for child_id in loaded.child_ids {
      if visited.get(child_id) is None {
        visited[child_id] = true
        queue.push(child_id)
      }
    }
  }
  logs.sort_by((a, b) => a.id.compare(b.id))
  (logs, job_records)
}

///|
/// Walk upward from `start_id` inside one store (`by_id` maps session id ->
/// log file path), matching `<parent>-sr-N` naming first and cached/parsed
/// `child_ids` references second, to recover the topmost root session id.
pub async fn resolve_root_session_id(
  cache : ParsedSessionCache,
  by_id : Map[String, String],
  start_id : String,
) -> String {
  let mut current = start_id
  let seen : Map[String, Bool] = Map([(start_id, true)])
  let sorted_ids = by_id.keys().collect()
  sorted_ids.sort()
  while true {
    if @trajectory.parent_session_of(current) is Some(parent) &&
      by_id.get(parent) is Some(_) &&
      seen.get(parent) is None {
      seen[parent] = true
      current = parent
      continue
    }
    let mut found_parent : String? = None
    for candidate in sorted_ids {
      if candidate == current || seen.get(candidate) is Some(_) {
        continue
      }
      guard by_id.get(candidate) is Some(path) else { continue }
      let (cached, _, _, _, _) = cache.load_file(path)
      if cached is Some(cached) && cached.child_ids.contains(current) {
        found_parent = Some(candidate)
        break
      }
    }
    match found_parent {
      Some(parent) => {
        seen[parent] = true
        current = parent
      }
      None => break
    }
  }
  current
}

///|
/// Outcome of serving one `/api/trajectory/<id>` request through the shared
/// cursor-check -> LRU cache -> lazy/full serialization pipeline.
pub(all) enum ServeTrajectoryResult {
  Served(String)
  NotFound(String)
}

///|
/// Execute the shared `/api/trajectory/<id>` pipeline across CLI `inspect` and
/// Desktop's loopback bridge:
/// 1. Return `{"unchanged":true,"cursor":token}` when complete and matching `cursor`.
/// 2. Hit `cache` when complete, or invoke `assemble` on miss.
/// 3. Keep incomplete assemblies (`-partial`) ephemeral outside the cache.
/// 4. Slice `?turn=` or serialize full/lazy viewer JSON with consistent `now_ms`.
pub async fn serve_trajectory(
  root_id : String,
  token : String,
  incomplete~ : Bool = false,
  cache : TrajectoryCache,
  cache_key : String,
  cursor? : String,
  lazy_mode~ : Bool = false,
  expand~ : Array[String] = [],
  turn_id? : String,
  now_ms~ : () -> Int64,
  assemble : async () -> (
    Array[@trajectory.ParsedSessionLog],
    Array[@trajectory.JobMetadata],
    Bool,
  )?,
) -> ServeTrajectoryResult {
  if turn_id is None && !incomplete && cursor is Some(seen) && seen == token {
    return Served(
      Json::object({
        "unchanged": Json::boolean(true),
        "cursor": Json::string(token),
      }).stringify(),
    )
  }
  let mut is_incomplete = incomplete
  let entry = match cache.get(cache_key, token) {
    Some(cached) if !is_incomplete => cached
    _ => {
      guard assemble() is Some((logs, job_records, assembly_incomplete)) else {
        return NotFound("no session file for \{root_id}")
      }
      is_incomplete = is_incomplete || assembly_incomplete
      if logs.is_empty() {
        return NotFound("no session file for \{root_id}")
      }
      let built = @trajectory.build_trajectory_parsed(
        root_id,
        logs,
        job_records~,
      )
      if is_incomplete {
        TrajectoryEntry::ephemeral("\{token}-partial", built)
      } else {
        cache.put(cache_key, token, built)
      }
    }
  }
  let cursor_value = if is_incomplete { "\{token}-partial" } else { token }
  if turn_id is Some(tid) {
    return match entry.turn_json(tid, cursor=cursor_value) {
      Some(body) => Served(body)
      None => NotFound("turn not found: \{tid}")
    }
  }
  let trace = entry.trace()
  let clock = if trace.live { now_ms() } else { trace.t_end_ms }
  Served(
    entry.viewer_json(cursor=cursor_value, lazy_mode~, expand~, now_ms=clock),
  )
}
