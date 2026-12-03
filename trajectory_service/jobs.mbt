///|
/// Maximum bytes returned by one background-job `.out` page (matching Desktop).
pub const MaxJobOutputBytes : Int32 = 65536

///|
/// A bounded UTF-8 page read from a background job's output file.
pub(all) struct OutputWindow {
  text : String
  start_offset : Int64
  next_offset : Int64
  size : Int64
  head_omitted : Bool
  stale : Bool
}

///|
/// One matching job record on disk together with its generation and `.out` path.
pub(all) struct JobHit {
  generation : String
  record : Json
  output_path : String?
}

///|
/// Trim leading/trailing incomplete UTF-8 sequences when slicing a byte window.
pub fn utf8_window(bytes : Bytes, tail : Bool) -> (Int32, Int32) {
  let mut start = 0
  if tail {
    while start < bytes.length() && (bytes[start].to_int() & 0xc0) == 0x80 {
      start += 1
    }
  }
  let mut end = bytes.length()
  if end > start {
    let mut lead = end - 1
    while lead > start && (bytes[lead].to_int() & 0xc0) == 0x80 {
      lead -= 1
    }
    let byte = bytes[lead].to_int()
    let width = if byte < 0x80 {
      1
    } else if byte < 0xe0 {
      2
    } else if byte < 0xf0 {
      3
    } else {
      4
    }
    if lead + width > end {
      end = lead
    }
  }
  (start, end)
}

///|
/// Read a UTF-8-aligned byte page from `path`, defaulting to the trailing
/// `max_bytes` tail when `cursor` is `None`.
pub async fn read_output_window(
  path : String,
  cursor~ : Int64? = None,
  max_bytes~ : Int32 = MaxJobOutputBytes,
) -> OutputWindow? {
  let file = @fs.open(path, mode=ReadOnly) catch { _ => return None }
  defer file.close()
  guard file.kind() is Regular else { return None }
  let size = file.size() catch { _ => return None }
  let clamped = if max_bytes < 4 {
    4
  } else if max_bytes > MaxJobOutputBytes {
    MaxJobOutputBytes
  } else {
    max_bytes
  }
  let limit = clamped.to_int64()
  let (start, tail) = match cursor {
    Some(offset) =>
      if offset > size {
        return Some({
          text: "",
          start_offset: size,
          next_offset: size,
          size,
          head_omitted: false,
          stale: true,
        })
      } else {
        (offset, false)
      }
    None => ((size - limit).max(0L), size > limit)
  }
  let length = (size - start).min(limit).to_int()
  let bytes = file.at(start).read_exactly(length) catch { _ => return None }
  let (skip, end) = utf8_window(bytes, tail)
  Some({
    text: @utf8.decode_lossy(bytes[skip:end]),
    start_offset: start + skip.to_int64(),
    next_offset: start + end.to_int64(),
    size,
    head_omitted: tail && start + skip.to_int64() > 0L,
    stale: false,
  })
}

///|
/// Convert an `OutputWindow` into the `/api/sessions/<key>/jobs/<job>` payload.
pub fn OutputWindow::to_json(self : OutputWindow) -> Json {
  {
    "text": Json::string(self.text),
    "start_offset": Json::number(self.start_offset.to_double()),
    "next_offset": Json::number(self.next_offset.to_double()),
    "size": Json::number(self.size.to_double()),
    "head_omitted": Json::boolean(self.head_omitted),
    "stale": Json::boolean(self.stale),
  }
}

///|
fn job_json_string(record : Json, name : String) -> String? {
  match record {
    Object(fields) =>
      match fields.get(name) {
        Some(String(value)) => Some(value)
        _ => None
      }
    _ => None
  }
}

///|
fn job_json_int(record : Json, name : String) -> Int64? {
  match record {
    Object(fields) =>
      match fields.get(name) {
        Some(Number(value, ..)) if value >= 0.0 && value <= 9007199254740991.0 =>
          Some(value.to_int64())
        _ => None
      }
    _ => None
  }
}

///|
fn job_json_bool(record : Json, name : String) -> Bool {
  match record {
    Object(fields) => fields.get(name) is Some(True)
    _ => false
  }
}

///|
/// Read a bounded JSON job metadata file from `path` (using the shared
/// `@wire.MaxJobRecordBytes` 8 MiB limit).
pub async fn read_job_record_file(path : String) -> Json? {
  let file = @fs.open(path, mode=ReadOnly) catch { _ => return None }
  defer file.close()
  guard file.kind() is Regular else { return None }
  let size = file.size() catch { _ => return None }
  guard size > 0L && size <= @wire.MaxJobRecordBytes else { return None }
  let bytes = file.at(0L).read_exactly(size.to_int()) catch { _ => return None }
  let record = @json.parse(@utf8.decode_lossy(bytes)) catch { _ => return None }
  guard record is Object(_) else { return None }
  Some(record)
}

///|
/// Find all generation matches for `job_id` under `jobs_dir`, ordered closest
/// to `start` when supplied or newest-started first otherwise.
pub async fn find_job_hits(
  jobs_dir : String,
  job_id : String,
  start~ : Int64? = None,
) -> Array[JobHit] {
  guard @wire.valid_job_component(job_id) else { return [] }
  let generations = @fs.readdir(jobs_dir, sort=true) catch { _ => return [] }
  let hits : Array[JobHit] = []
  for generation in generations {
    guard @wire.valid_job_component(generation) else { continue }
    let directory = "\{jobs_dir}/\{generation}"
    let kind = @fs.kind(directory, follow_symlink=false) catch { _ => continue }
    guard kind is Directory else { continue }
    let name = "\{@wire.job_storage_name(job_id)}.json"
    let record = read_job_record_file("\{directory}/\{name}") catch {
      _ => continue
    }
    guard record is Some(record) else { continue }
    guard job_json_string(record, "id") is Some(id) &&
      id == job_id &&
      job_json_string(record, "generation") == Some(generation) else {
      continue
    }
    let output_path = match job_json_string(record, "output_file") {
      Some(file) =>
        if @wire.valid_job_component(file) {
          Some("\{directory}/\{file}")
        } else {
          None
        }
      None => None
    }
    hits.push({ generation, record, output_path, })
  }
  fn started(hit : JobHit) -> Int64 {
    job_json_int(hit.record, "started_at_ms").unwrap_or(0L)
  }
  match start {
    Some(at) =>
      hits.sort_by((a, b) => {
        let (da, db) = ((started(a) - at).abs(), (started(b) - at).abs())
        if da != db {
          da.compare(db)
        } else {
          b.generation.compare(a.generation)
        }
      })
    None =>
      hits.sort_by((a, b) => {
        let (sa, sb) = (started(a), started(b))
        if sa != sb {
          sb.compare(sa)
        } else {
          b.generation.compare(a.generation)
        }
      })
  }
  hits
}

///|
/// Project a durable job JSON record into the viewer-facing `job` summary.
pub fn job_summary(hit : JobHit) -> Json {
  let record = hit.record
  let state = match record {
    Object(fields) => fields.get("state").unwrap_or(null)
    _ => null
  }
  let optional = name => {
    match job_json_string(record, name) {
      Some(value) => Json(value)
      None => null
    }
  }
  let optional_int = name => {
    match job_json_int(record, name) {
      Some(value) => Json(value.to_double())
      None => null
    }
  }
  Json::object({
    "id": Json(job_json_string(record, "id").unwrap_or("")),
    "generation": Json(hit.generation),
    "state": state,
    "command": Json(job_json_string(record, "command").unwrap_or("")),
    "description": optional("description"),
    "started_at_ms": optional_int("started_at_ms"),
    "finished_at_ms": optional_int("finished_at_ms"),
    "output_bytes": Json(
      job_json_int(record, "output_bytes").unwrap_or(0L).to_double(),
    ),
    "output_file": optional("output_file"),
    "output_truncated": Json(job_json_bool(record, "output_truncated")),
    "invalid_utf8": Json(job_json_bool(record, "invalid_utf8")),
    "output_error": optional("output_error"),
  })
}

///|
/// Map a durable job JSON `state` field into `@trajectory.SpanStatus`.
pub fn job_span_status(record : Json) -> @trajectory.SpanStatus {
  match record {
    Object(fields) =>
      match fields.get("state") {
        Some(Object(state)) =>
          match state.get("kind") {
            Some(String("exited")) =>
              match state.get("code") {
                Some(Number(0.0, ..)) => Succeeded
                _ => Failed
              }
            Some(String("stopped" | "interrupted")) => Interrupted
            _ => Running
          }
        _ => Running
      }
    _ => Running
  }
}

///|
/// Collect `(sort_key, (path, mtime_s, mtime_ns, size))` stamps for every
/// durable job metadata file under `jobs_dir` (`stat` only).
pub async fn session_job_stamps(
  jobs_dir : String,
  session_id : String,
) -> Array[(String, (String, Int64, Int32, Int64))] {
  let generations = @fs.readdir(jobs_dir, sort=true) catch { _ => return [] }
  let out : Array[(String, (String, Int64, Int32, Int64))] = []
  for generation in generations {
    guard @wire.valid_job_component(generation) else { continue }
    let dir = "\{jobs_dir}/\{generation}"
    let kind = @fs.kind(dir, follow_symlink=false) catch { _ => continue }
    guard kind is Directory else { continue }
    let files = @fs.readdir(dir, sort=true) catch { _ => continue }
    for file in files {
      guard file.has_suffix(".json") else { continue }
      let path = "\{dir}/\{file}"
      let (seconds, nanoseconds, size) = path_stamp(path)
      out.push(
        (
          "\{session_id}/jobs/\{generation}/\{file}",
          (path, seconds.unwrap_or(0L), nanoseconds, size),
        ),
      )
    }
  }
  out
}

///|
/// Read lightweight `@trajectory.JobMetadata` entries for one session without
/// touching any `.out` output files.
pub async fn read_session_job_metadata(
  jobs_dir : String,
  session_id : String,
) -> Array[@trajectory.JobMetadata] {
  let entries = session_job_stamps(jobs_dir, session_id)
  let records : Array[@trajectory.JobMetadata] = []
  for entry in entries {
    let path = entry.1.0
    let record = read_job_record_file(path) catch { _ => continue }
    guard record is Some(record) else { continue }
    guard job_json_string(record, "id") is Some(job_id) &&
      job_json_int(record, "started_at_ms") is Some(started_at_ms) else {
      continue
    }
    records.push({
      session_id,
      job_id,
      started_at_ms,
      finished_at_ms: job_json_int(record, "finished_at_ms"),
      status: job_span_status(record),
    })
  }
  records
}

///|
/// Build the shared `/api/sessions/<key>/jobs/<job>` JSON response for one
/// resolved `JobHit`.
pub async fn build_job_hit_reply_json(
  hit : JobHit,
  cursor~ : Int64? = None,
  max_bytes~ : Int32 = MaxJobOutputBytes,
) -> Json {
  let job = job_summary(hit)
  let output : Json = match hit.output_path {
    None =>
      match job_json_string(hit.record, "output_error") {
        Some(error) => Json::object({ "error": Json(error) })
        None => Json::object({ "error": "this job kept no output file" })
      }
    Some(path) =>
      match read_output_window(path, cursor~, max_bytes~) {
        None => Json::object({ "error": "the output file cannot be read" })
        Some(window) => window.to_json()
      }
  }
  { "found": true, "job": job, "output": output }
}

///|
/// Resolve a job record under `jobs_dir` and build the shared
/// `/api/sessions/<key>/jobs/<job>` JSON envelope.
pub async fn job_reply_json(
  jobs_dir : String,
  job_id : String,
  start~ : Int64? = None,
  cursor~ : Int64? = None,
  max_bytes~ : Int32 = MaxJobOutputBytes,
) -> Json {
  let hits = find_job_hits(jobs_dir, job_id, start~)
  match hits.get(0) {
    Some(hit) => build_job_hit_reply_json(hit, cursor~, max_bytes~)
    None =>
      {
        "found": false,
        "error": Json::string("no saved record for job \{job_id}"),
      }
  }
}
