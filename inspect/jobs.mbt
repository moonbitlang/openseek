// Serving a background job's durable record and a bounded tail of the file it
// wrote, delegating shared parsing and byte-paging to `trajectory_service`.

///|
fn jobs_dir_beside(session_path : String, session_id : String) -> String? {
  guard valid_session_id(session_id) else { return None }
  match session_path =~ re"^(.|\n)*[/\\]" {
    true => {
      let cut = session_path.length() - path_tail(session_path).length()
      let parent = session_path[:cut].to_owned()
      Some(join_path(trim_trailing_path_separators(parent), "jobs"))
    }
    false => None
  }
}

///|
/// List `(sort_key, (path, mtime_s, mtime_ns, size))` stamps for every durable
/// job metadata file under one session's `jobs/` directory (`stat` only).
async fn session_job_stamps(
  session_path : String,
  session_id : String,
) -> Array[(String, (String, Int64, Int32, Int64))] {
  guard jobs_dir_beside(session_path, session_id) is Some(jobs_dir) else {
    return []
  }
  @trajectory_service.session_job_stamps(jobs_dir, session_id)
}

///|
/// Read lightweight job timing and outcome metadata for one session without
/// reading `.out` log bodies.
async fn read_session_job_metadata(
  session_path : String,
  session_id : String,
) -> Array[@trajectory.JobMetadata] {
  guard jobs_dir_beside(session_path, session_id) is Some(jobs_dir) else {
    return []
  }
  @trajectory_service.read_session_job_metadata(jobs_dir, session_id)
}

///|
/// Serve one job of one session: its record plus a page of its output.
async fn job_reply(
  session_path : String,
  session_id : String,
  job_id : String,
  start~ : Int64?,
  cursor~ : Int64?,
) -> Reply {
  let directory = match jobs_dir_beside(session_path, session_id) {
    Some(dir) => dir
    None =>
      return json_reply({
        "found": false,
        "error": "this session file has no job store beside it",
      })
  }
  json_reply(
    @trajectory_service.job_reply_json(directory, job_id, start~, cursor~),
  )
}
