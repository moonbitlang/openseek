///|
/// Validated target for serving a live or archived run's trajectory and job
/// outputs over the desktop's loopback HTTP bridge.
pub(all) struct TrajectoryTarget {
  session : String
  workspace : @pathx.Absolute
  root : @pathx.Absolute
  title : String
  archived : Bool
}

///|
pub fn TrajectoryTarget::in_run(
  self : TrajectoryTarget,
  candidate : String,
) -> Bool {
  @trajectory.belongs_to_run(self.session, candidate)
}

///|
/// Check whether `candidate` belongs to `target`'s session tree, covering both
/// legacy `-sr-N` child naming and UUIDv7 sub-agent sessions discovered on disk.
async fn trajectory_target_includes_session(
  target : TrajectoryTarget,
  candidate : String,
) -> Bool {
  guard @session_store.safe_session_id(candidate) else { return false }
  if target.in_run(candidate) {
    return true
  }
  let family = @session_store.family_in(target.root, target.session) catch {
    _ => [target.session]
  }
  family.contains(candidate)
}

///|
/// Return whether `target` owns `session_id` (root, `-sr-N`, or UUIDv7 sub-agent).
pub async fn EngineManager::trajectory_has_session(
  self : EngineManager,
  target : TrajectoryTarget,
  session_id : String,
) -> Bool {
  ignore(self)
  trajectory_target_includes_session(target, session_id)
}

///|
/// Validate a trajectory view request against registered workspaces and stores.
pub async fn EngineManager::resolve_trajectory_target(
  self : EngineManager,
  payload : @protocol.SessionTrajectoryPayload,
) -> TrajectoryTarget {
  let export_req = SessionExport::SessionExport(self, {
    session: payload.session,
    workspace: payload.workspace,
    title: payload.title,
    archived: payload.archived,
  })
  {
    session: export_req.session,
    workspace: export_req.workspace,
    root: export_req.root,
    title: export_req.title,
    archived: payload.archived,
  }
}

///|
let bridge_parsed_cache : @trajectory_service.ParsedSessionCache = @trajectory_service.ParsedSessionCache::new(
  max_entries=256,
)

///|
let bridge_trajectory_cache : @trajectory_service.TrajectoryCache = @trajectory_service.TrajectoryCache::new(
  max_entries=8,
)

///|
fn session_jobs_dir(root : @pathx.Absolute, session_id : String) -> String {
  root.join("sessions").join(session_id).join("jobs").to_string()
}

///|
async fn trajectory_run_cursor(target : TrajectoryTarget) -> (String, Bool) {
  let family = @session_store.family_in(target.root, target.session) catch {
    _ => [target.session]
  }
  let mut incomplete = false
  let stamp_pairs : Array[(String, (String, Int64, Int32, Int64))] = []
  for id in family {
    guard @session_store.safe_session_id(id) else { continue }
    let session_dir = target.root.join("sessions").join(id)
    let log_path = session_dir.join("openseek_session-\{id}.jsonl").to_string()
    let (sec_opt, ns, size) = @trajectory_service.path_stamp(log_path)
    if sec_opt is None {
      incomplete = true
    }
    stamp_pairs.push((id, (log_path, sec_opt.unwrap_or(0L), ns, size)))
    for
      pair in @trajectory_service.session_job_stamps(
        session_jobs_dir(target.root, id),
        id,
      ) {
      stamp_pairs.push(pair)
    }
  }
  (@trajectory_service.sort_stamp_token(stamp_pairs), incomplete)
}

///|
async fn load_parsed_session_cached(
  root : @pathx.Absolute,
  session_id : String,
) -> (@session_log.ParsedLog, Array[String]) {
  let log_path = root
    .join("sessions")
    .join(session_id)
    .join("openseek_session-\{session_id}.jsonl")
    .to_string()
  let (sec_opt, ns, byte_size) = @trajectory_service.path_stamp(log_path)
  if sec_opt is Some(sec) {
    let cached = bridge_parsed_cache.load_with_reader(
      log_path,
      sec,
      ns,
      byte_size,
      (offset, head_anchor, tail_anchor) => {
        match
          @session_record.read_incremental(
            root,
            session_id,
            offset~,
            head_anchor~,
            tail_anchor~,
          ) {
          Append(tail_bytes) => Append(tail_bytes)
          Reset(full_bytes) => Reset(full_bytes)
        }
      },
    )
    return (cached.parsed, cached.child_ids)
  }
  let text = @session_record.read_text(root, session_id)
  let parsed = @session_log.parse_events(text)
  (parsed, @trajectory.child_session_ids_from_events(parsed.events))
}

///|
/// Shared `/api/trajectory/<session>` / `?turn=` assembly helper backed by
/// `@trajectory_service.serve_trajectory`.
async fn EngineManager::serve_trajectory_request(
  self : EngineManager,
  target : TrajectoryTarget,
  cursor? : String,
  lazy_mode~ : Bool = false,
  expand~ : Array[String] = [],
  turn_id? : String,
) -> @trajectory_service.ServeTrajectoryResult {
  let (current_cursor, stamp_incomplete) = trajectory_run_cursor(target)
  let cache_key = "\{target.root}|\{target.session}"
  @trajectory_service.serve_trajectory(
    target.session,
    current_cursor,
    incomplete=stamp_incomplete,
    bridge_trajectory_cache,
    cache_key,
    cursor?,
    lazy_mode~,
    expand~,
    turn_id?,
    now_ms=() => @async.now(),
    () => {
      let record_guard = self.begin_record_read(target.session)
      defer self.end_record_read(target.session, record_guard)
      let family = @session_store.family_in(target.root, target.session) catch {
        error => raise EngineError("trajectory load failed: \{error}")
      }
      let mut incomplete = false
      let mut root_error : Error? = None
      let (parsed_logs, job_records) = @trajectory_service.collect_run_inputs(
        target.session,
        family,
        entry_id => {
          let (parsed, child_ids) = load_parsed_session_cached(
            target.root,
            entry_id,
          ) catch {
            error => {
              incomplete = true
              if entry_id == target.session {
                root_error = Some(error)
              }
              return None
            }
          }
          Some({
            parsed,
            child_ids,
            job_records: @trajectory_service.read_session_job_metadata(
              session_jobs_dir(target.root, entry_id),
              entry_id,
            ),
            fallback_title: if entry_id == target.session &&
              !target.title.is_empty() {
              Some(target.title)
            } else {
              None
            },
          })
        },
      )
      if root_error is Some(error) {
        raise EngineError("trajectory load failed: \{error}")
      }
      Some((parsed_logs, job_records, incomplete))
    },
  )
}

///|
/// Build `/api/trajectory/<session>` JSON, returning `{"unchanged":true,"cursor":token}`
/// when the caller's `cursor` matches the current file/job mtime+size fingerprint.
/// When `lazy` is `true`, large multi-turn runs return only structural
/// envelopes plus the latest turn's subtree (and any `expand` turn subtrees)
/// along with precomputed `lazy_summary` aggregates.
pub async fn EngineManager::trajectory_json(
  self : EngineManager,
  target : TrajectoryTarget,
  cursor? : String,
  lazy_mode~ : Bool = false,
  expand~ : Array[String] = [],
) -> String {
  match self.serve_trajectory_request(target, cursor?, lazy_mode~, expand~) {
    Served(body) => body
    NotFound(message) => raise EngineError(message)
  }
}

///|
/// Return one folded turn's descendant spans as `/api/trajectory/<id>?turn=<id>`
/// JSON, reusing the cached parsed run when the underlying files have not moved.
pub async fn EngineManager::trajectory_turn_json(
  self : EngineManager,
  target : TrajectoryTarget,
  turn_id : String,
) -> String? {
  match self.serve_trajectory_request(target, turn_id~) {
    Served(body) => Some(body)
    NotFound(_) => None
  }
}

///|
/// Parse `/api/desktop/open_job?session=...&job=...&start=...` using the shared
/// query parser in `@trajectory_service`.
pub fn parse_open_job_query(raw_path : String) -> (String, String, Int64?) {
  @trajectory_service.parse_open_job_query(raw_path)
}

///|
/// Extract the run or session key carried by a trajectory `/api/*` route, if any.
pub fn parse_api_route_session(raw_path : String) -> String? {
  match @trajectory_service.parse_api_route(raw_path) {
    Trajectory(id~, ..) => Some(id)
    SessionJob(key~, ..) | SessionEnvelope(key~, ..) => Some(key)
    Sessions | SessionFile(_) | Unknown(_) => None
  }
}

///|
/// Dispatch one shared `/api/*` trajectory HTTP request using
/// `@trajectory_service.parse_api_route`, returning `(code, reason, body)` or
/// `None` for non-trajectory routes (`/` / `/viz_app.js` / unknown).
pub async fn EngineManager::trajectory_api_reply(
  self : EngineManager,
  target_for_session : (String) -> TrajectoryTarget?,
  latest_target : TrajectoryTarget?,
  raw_path : String,
) -> (Int32, String, String)? {
  match @trajectory_service.parse_api_route(raw_path) {
    Sessions =>
      match latest_target {
        Some(target) => Some((200, "OK", self.trajectory_sessions_json(target)))
        None => Some((200, "OK", "[]"))
      }
    Trajectory(id~, cursor~, lazy_mode~, expand~, turn_id~, ..) =>
      match target_for_session(id) {
        Some(target) =>
          match
            (self.serve_trajectory_request(
              target,
              cursor?,
              lazy_mode~,
              expand~,
              turn_id?,
            ) catch {
              error =>
                return Some(
                  (
                    500,
                    "Internal Server Error",
                    Json::object({ "error": Json::string("\{error}") }).stringify(),
                  ),
                )
            }) {
            Served(body) => Some((200, "OK", body))
            NotFound(_) =>
              Some(
                (
                  404,
                  "Not Found",
                  Json::object({
                    "error": Json::string(
                      match turn_id {
                        Some(_) => "turn not found"
                        None => "trajectory not found"
                      },
                    ),
                    "turn_id": Json::string(turn_id.unwrap_or("")),
                  }).stringify(),
                ),
              )
          }
        None =>
          Some(
            (
              404,
              "Not Found",
              Json::object({
                "error": Json::string("trajectory not registered"),
              }).stringify(),
            ),
          )
      }
    SessionJob(key~, job_id~, start_hint~, cursor~, max_bytes~) =>
      match target_for_session(key) {
        Some(target) =>
          Some(
            (
              200,
              "OK",
              self.trajectory_job_reply_json(
                target,
                key,
                job_id,
                start_hint?,
                cursor?,
                max_bytes~,
              ),
            ),
          )
        None =>
          Some(
            (
              200,
              "OK",
              Json::object({
                "found": Json::boolean(false),
                "error": Json::string("there is no saved record for this job"),
              }).stringify(),
            ),
          )
      }
    SessionEnvelope(key~, known_bytes~) =>
      match target_for_session(key) {
        Some(target) =>
          Some(
            (
              200,
              "OK",
              self.trajectory_session_envelope_json(target, key, known_bytes?),
            ),
          )
        None => Some((200, "OK", "{\"found\":false}"))
      }
    SessionFile(_) | Unknown(_) => None
  }
}

///|
/// Build `/api/sessions` rows for the registered run and its descendants.
pub async fn EngineManager::trajectory_sessions_json(
  self : EngineManager,
  target : TrajectoryTarget,
) -> String {
  ignore(self)
  let family = @session_store.family_in(target.root, target.session) catch {
    _ => [target.session]
  }
  let root_label = target.workspace.to_path().basename().to_owned()
  let rows : Array[Json] = []
  for id in family {
    guard @session_store.safe_session_id(id) else { continue }
    let log_path = target.root
      .join("sessions")
      .join(id)
      .join("openseek_session-\{id}.jsonl")
      .to_string()
    let (last_active, _, _) = @trajectory_service.path_stamp(log_path)
    let prompt_from_log = match
      (Some(load_parsed_session_cached(target.root, id)) catch { _ => None }) {
      Some((parsed, _)) => @trajectory_service.first_prompt_of(parsed.events)
      None => ""
    }
    let first_prompt = if !prompt_from_log.is_empty() {
      prompt_from_log
    } else if id == target.session {
      target.title
    } else {
      ""
    }
    rows.push(
      @trajectory.session_row_json(
        key=id,
        id~,
        root=target.root.to_string(),
        root_label~,
        run_root=target.session,
        is_marker=false,
        last_active?=last_active.map(seconds => seconds.to_double()),
        first_prompt~,
      ),
    )
  }
  Json::array(rows).stringify()
}

///|
/// Build `/api/sessions/<key>` JSON envelope (`found`, `events`, `events_bytes`,
/// or `unchanged` when `known_bytes` matches).
pub async fn EngineManager::trajectory_session_envelope_json(
  self : EngineManager,
  target : TrajectoryTarget,
  session_id : String,
  known_bytes? : Int64,
) -> String {
  ignore(self)
  guard trajectory_target_includes_session(target, session_id) else {
    return "{\"found\":false}"
  }
  let path = target.root
    .join("sessions")
    .join(session_id)
    .join("openseek_session-\{session_id}.jsonl")
    .to_string()
  @trajectory_service.session_envelope_json(path, known_bytes~).stringify()
}

///|
/// Resolve the persisted generation folder for `(session_id, job_id)` closest
/// to `start_hint` when supplied.
pub async fn EngineManager::resolve_job_generation(
  self : EngineManager,
  target : TrajectoryTarget,
  session_id : String,
  job_id : String,
  start_hint? : Int64,
) -> String? {
  guard trajectory_target_includes_session(target, session_id) &&
    @wire.valid_job_component(job_id) else {
    return None
  }
  let directory = jobs_store_path(target.root, session_id)
  if @trajectory_service.find_job_hits(directory, job_id, start=start_hint).get(
      0,
    )
    is Some(hit) {
    return Some(hit.generation)
  }
  let scope : @protocol.JobsScope = {
    session: session_id,
    workspace: Some(target.workspace.to_string()),
    archived: target.archived,
  }
  if self.jobs_engine(scope, directory) is Some(engine) {
    try engine.jobs_snapshot() catch {
      _ => ()
    } noraise {
      JobsSnapshot(jobs~, ..) =>
        if jobs.iter().find_first(j => j.id == job_id) is Some(live) {
          return Some(live.generation)
        }
      _ => ()
    }
  }
  None
}

///|
/// Build `/api/sessions/<key>/jobs/<job>` JSON response with UTF-8-safe tailing.
pub async fn EngineManager::trajectory_job_reply_json(
  self : EngineManager,
  target : TrajectoryTarget,
  session_id : String,
  job_id : String,
  start_hint? : Int64,
  cursor? : Int64,
  max_bytes~ : Int32 = @trajectory_service.MaxJobOutputBytes,
) -> String {
  guard trajectory_target_includes_session(target, session_id) &&
    @wire.valid_job_component(job_id) else {
    return Json::object({
      "found": Json::boolean(false),
      "error": Json::string("invalid job request"),
    }).stringify()
  }
  let directory = jobs_store_path(target.root, session_id)
  let scope : @protocol.JobsScope = {
    session: session_id,
    workspace: Some(target.workspace.to_string()),
    archived: target.archived,
  }
  guard @trajectory_service.find_job_hits(directory, job_id, start=start_hint).get(
      0,
    )
    is Some(initial_hit) else {
    return Json::object({
      "found": Json::boolean(false),
      "error": Json::string("no saved record for job \{job_id}"),
    }).stringify()
  }
  let mut hit = initial_hit
  if @trajectory_service.job_span_status(hit.record) is Running &&
    self.jobs_engine(scope, directory) is Some(engine) {
    try engine.jobs_snapshot() catch {
      _ => ()
    } noraise {
      JobsSnapshot(jobs~, ..) =>
        if jobs
          .iter()
          .find_first(j => j.generation == hit.generation && j.id == job_id)
          is Some(live) {
          let output_path = match live.output_file {
            Some(file) if @wire.valid_job_component(file) =>
              Some("\{directory}/\{hit.generation}/\{file}")
            _ => None
          }
          hit = {
            generation: hit.generation,
            record: live.to_json(),
            output_path,
          }
        }
      _ => ()
    }
  }
  @trajectory_service.build_job_hit_reply_json(hit, cursor~, max_bytes~).stringify()
}
