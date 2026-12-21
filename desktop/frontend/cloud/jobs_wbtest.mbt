///|
fn cloud_job_record(id : String, state : @wire.JobState) -> @wire.JobRecord {
  {
    generation: "gen-1",
    id,
    state,
    revision: 2,
    command: "worker",
    description: None,
    cwd: None,
    started_at_ms: 1L,
    backgrounded_at_ms: 2L,
    finished_at_ms: None,
    last_output_at_ms: None,
    output_file: Some("job.out"),
    output_persistent: true,
    output_bytes: 0L,
    output_chars: 0,
    output_truncated: false,
    invalid_utf8: false,
    output_error: None,
    persistence_error: None,
    cleanup_error: None,
    data: None,
    subagent: None,
  }
}

///|
fn extract_command_request_id(body : String) -> String? {
  let json = @json.parse(body) catch { _ => return None }
  match json {
    { "command": { "request_id": String(request_id), .. }, .. } =>
      Some(request_id)
    _ => None
  }
}

///|
test "job_connection requires an active stream with a baseline sequence" {
  let empty = Conversation::empty()
  assert_true(empty.job_connection("token", "session") is None)
  let stream = StreamLease::new()
  let without_baseline = { ..empty, stream: Some(stream), last_seq: None, }
  assert_true(without_baseline.job_connection("token", "session") is None)
  let ready = { ..without_baseline, last_seq: Some(1), }
  assert_true(ready.job_connection("token", "session") is Some(_))
  stream.close()
  assert_true(ready.job_connection("token", "session") is None)
}

///|
async fn check_jobs_instance_not_running() -> Unit {
  let (state, stream) = prediction_watch()
  defer stream.close()
  guard state.conversations["session"].job_connection("token", "session")
    is Some(conn) else {
    fail("expected active job connection")
  }
  let restore = mock_control_http(409, "instance_not_running", (_, _, _, _) => {
    ()
  })
  defer restore()
  let reply = conn.list_jobs()
  assert_true(reply.jobs.is_empty())
  assert_true(stream.job_replies.is_empty())
  let stop_rejected = try {
    ignore(conn.stop_job("gen-1", "bg-1"))
    false
  } catch {
    @cloud_client.RequestError(RemoteMessage("No running instance")) => true
    _ => false
  }
  assert_true(stop_rejected)
  assert_true(stream.job_replies.is_empty())
}

///|
async fn check_jobs_snapshot_before_http_202() -> Unit {
  let (state, stream) = prediction_watch()
  defer stream.close()
  guard state.conversations["session"].job_connection("token", "session")
    is Some(conn) else {
    fail("expected active job connection")
  }
  let running = cloud_job_record("bg-1", Running)
  let finished = cloud_job_record("bg-2", Exited(0))
  let observed : Array[State] = []
  let restore = mock_control_http(202, "{\"accepted\":true}", (_, _, _, body) => {
    if extract_command_request_id(body) is Some(request_id) {
      observed.push(
        native_event(
          state,
          stream,
          None,
          901,
          @wire.JobsSnapshot(request_id~, jobs=[running, finished]),
        ),
      )
    }
  })
  defer restore()
  let reply = conn.list_jobs()
  assert_eq(observed.length(), 1)
  assert_eq(observed[0].conversations["session"].last_seq, Some(901))
  assert_eq(reply.jobs.length(), 2)
  assert_eq(reply.jobs[0].job.id, "bg-1")
  assert_true(reply.jobs[0].controllable)
  assert_eq(reply.jobs[1].job.id, "bg-2")
  assert_false(reply.jobs[1].controllable)
  assert_true(stream.job_replies.is_empty())
}

///|
async fn check_job_stop_result_ignores_unrelated_request_id() -> Unit {
  let (state, stream) = prediction_watch()
  defer stream.close()
  guard state.conversations["session"].job_connection("token", "session")
    is Some(conn) else {
    fail("expected active job connection")
  }
  let observed : Array[State] = []
  let restore = mock_control_http(202, "{\"accepted\":true}", (_, _, _, body) => {
    if extract_command_request_id(body) is Some(request_id) {
      let after_unrelated = native_event(
        state,
        stream,
        None,
        901,
        @wire.JobStopResult(
          request_id="unrelated-request",
          generation="gen-1",
          job_id="bg-1",
          outcome=AlreadyTerminal,
        ),
      )
      let after_match = native_event(
        after_unrelated,
        stream,
        None,
        902,
        @wire.JobStopResult(
          request_id~,
          generation="gen-1",
          job_id="bg-1",
          outcome=Stopped,
        ),
      )
      observed.push(after_match)
    }
  })
  defer restore()
  let reply = conn.stop_job("gen-1", "bg-1")
  assert_eq(observed.length(), 1)
  assert_eq(observed[0].conversations["session"].last_seq, Some(902))
  assert_true(reply.outcome is Stopped)
  assert_true(stream.job_replies.is_empty())
  let (mismatch_state, mismatch_stream) = prediction_watch()
  defer mismatch_stream.close()
  guard mismatch_state.conversations["session"].job_connection(
      "token", "session",
    )
    is Some(mismatch_conn) else {
    fail("expected active job connection")
  }
  let restore_mismatch = mock_control_http(202, "{\"accepted\":true}", (
    _,
    _,
    _,
    body,
  ) => {
    if extract_command_request_id(body) is Some(request_id) {
      ignore(
        native_event(
          mismatch_state,
          mismatch_stream,
          None,
          901,
          @wire.JobStopResult(
            request_id~,
            generation="gen-1",
            job_id="other-job",
            outcome=Stopped,
          ),
        ),
      )
    }
  })
  defer restore_mismatch()
  let malformed = try {
    ignore(mismatch_conn.stop_job("gen-1", "bg-1"))
    false
  } catch {
    @cloud_client.RequestError(Malformed) => true
    _ => false
  }
  assert_true(malformed)
  assert_true(mismatch_stream.job_replies.is_empty())
}
