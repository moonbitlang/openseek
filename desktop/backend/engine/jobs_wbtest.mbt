///|
async test "job log pages follow byte cursors across multibyte output and no newline" {
  let root = @fs.tmpdir(prefix="job-page-")
  defer @fs.remove(root, recursive=true)
  let path = "\{root}/job.out"
  @fs.write_text(path, "a你好🙂tail")
  let first = read_job_page(path, Some(0L), 5)
  assert_eq(first.text, "a你")
  assert_eq(first.next_offset, 4L)
  let second = read_job_page(path, Some(first.next_offset), 4)
  assert_eq(second.text, "好")
  let third = read_job_page(path, Some(second.next_offset), 4)
  assert_eq(third.text, "🙂")
  let tail = read_job_page(path, None, 7)
  assert_eq(tail.text, "tail")
  assert_eq(tail.next_offset, 15L)
  @fs.write_text(path, "more", append=true, create_mode=OpenOrCreate)
  let more = read_job_page(path, Some(tail.next_offset), 65536)
  assert_eq(more.text, "more")
  assert_false(more.more)
  @fs.write_text(path, "short")
  try read_job_page(path, Some(more.next_offset), 65536) catch {
    EngineError(message) => assert_true(message.contains("truncated"))
    error => fail("unexpected error: \{error}")
  } noraise {
    _ => fail("truncation must be explicit")
  }
  @fs.remove(path)
  try read_job_page(path, None, 65536) catch {
    @os_error.OsError(kind, ..) => assert_true(kind is NotFound)
    error => fail("unexpected error: \{error}")
  } noraise {
    _ => fail("missing log must not read as empty")
  }
}

///|
async test "job output pages are bounded for a large retained file" {
  let root = @fs.tmpdir(prefix="job-large-")
  defer @fs.remove(root, recursive=true)
  let path = "\{root}/large.out"
  @fs.write_text(path, "x".repeat(200000))
  let page = read_job_page(path, Some(0L), 65536)
  assert_eq(page.text.length(), 65536)
  assert_true(page.more)
  let tail = read_job_page(path, None, 65536)
  assert_eq(tail.text.length(), 65536)
  assert_eq(tail.start_offset, 134464L)
  assert_eq(tail.next_offset, 200000L)
}

///|
fn job_record_fixture() -> @wire.JobRecord {
  {
    generation: "gen-1",
    id: "bg-1",
    revision: 1,
    command: "sleep 30",
    description: None,
    cwd: None,
    state: Running,
    started_at_ms: 1L,
    backgrounded_at_ms: 2L,
    finished_at_ms: None,
    last_output_at_ms: None,
    output_file: Some("fg-1.out"),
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
async test "job history distinguishes dead owner from disconnected client and malformed metadata" {
  let root = @fs.tmpdir(prefix="job-history-")
  defer @fs.remove(root, recursive=true)
  @fs.mkdir("\{root}/gen-1")
  let record = job_record_fixture()
  @fs.write_text("\{root}/gen-1/bg-1.json", record.to_json().stringify())
  assert_eq(read_job_record(root, "gen-1", "bg-1"), record)
  let unknown = job_view(root, record, false)
  assert_true(unknown.error is Some(_))
  assert_true(unknown.job.state is Running)
  let owner = @fs.open(
    "\{root}/gen-1/owner.lock",
    mode=ReadWrite,
    create_mode=CreateNew,
  )
  owner.lock(Exclusive)
  let external = job_view(root, record, false)
  assert_true(external.job.state is Running)
  assert_false(external.controllable)
  let unavailable = job_view(root, record, false, refresh_failed=true)
  assert_true(
    unavailable.error is Some(message) &&
    message.contains("could not be refreshed"),
  )
  assert_false(unavailable.controllable)
  // Unlock before closing: a child process that a concurrent test is starting
  // holds a copy of this descriptor, and so the lock, until its exec.
  owner.unlock()
  owner.close()
  let interrupted = job_view(root, record, false)
  assert_true(interrupted.job.state is Interrupted)
  let live = job_view(root, record, true)
  assert_true(live.controllable)
  @fs.write_text("\{root}/gen-1/bg-1.json", "{}")
  try read_job_record(root, "gen-1", "bg-1") catch {
    _ => ()
  } noraise {
    _ => fail("corrupt metadata must not disappear silently")
  }
}

///|
async test "Desktop reads job metadata up to 8 MiB" {
  let root = @fs.tmpdir(prefix="job-record-size-")
  defer @fs.remove(root, recursive=true)
  @fs.mkdir("\{root}/gen-1")
  let record = job_record_fixture()
  let path = "\{root}/gen-1/bg-1.json"
  let json = record.to_json().stringify()
  @fs.write_text(
    path,
    json + " ".repeat(@wire.MaxJobRecordBytes.to_int() - json.length()),
  )
  assert_eq(read_job_record(root, "gen-1", "bg-1"), record)
  @fs.write_text(path, " ", append=true)
  try read_job_record(root, "gen-1", "bg-1") catch {
    EngineError(message) => assert_eq(message, "job metadata exceeds 8 MiB")
    error => fail("unexpected error: \{error}")
  } noraise {
    _ => fail("accepted oversized job metadata")
  }
}

///|
async test "a history page of large records stops early and the next one goes on from it" {
  let root = @fs.tmpdir(prefix="job-history-bytes-")
  defer @fs.remove(root, recursive=true)
  @fs.mkdir("\{root}/gen-1")
  @fs.write_text("\{root}/gen-1/owner.lock", "")
  // Five records whose traces carry 1,000 bytes each, under a 2,500-byte
  // page: three fit before a page is full.
  let trace : Json = {
    "ptc_calls": [{ "name": "large", "content": "x".repeat(990) }],
  }
  for index in 1..<=5 {
    let record = {
      ..job_record_fixture(),
      id: "bg-\{index}",
      state: Exited(0),
      data: Some(trace),
    }
    @fs.write_text(
      "\{root}/gen-1/bg-\{index}.json",
      record.to_json().stringify(),
    )
  }
  let first = job_history_page(root, Map([]), 0, [], max_bytes=2500)
  assert_eq(first.jobs.map(view => view.job.id), ["bg-5", "bg-4", "bg-3"])
  assert_eq(first.next_offset, Some(3))
  let second = job_history_page(root, Map([]), 3, [], max_bytes=2500)
  assert_eq(second.jobs.map(view => view.job.id), ["bg-2", "bg-1"])
  assert_eq(second.next_offset, None)
}

///|
async test "history decodes only its requested page and preserves runtime job order" {
  let root = @fs.tmpdir(prefix="job-history-pages-")
  defer @fs.remove(root, recursive=true)
  @fs.mkdir("\{root}/gen-1")
  @fs.write_text("\{root}/gen-1/owner.lock", "")
  for index in 1..<=101 {
    let record = {
      ..job_record_fixture(),
      id: "bg-\{index}",
      state: Exited(0),
    }
    @fs.write_text(
      "\{root}/gen-1/bg-\{index}.json",
      if index == 1 {
        "corrupt old metadata"
      } else {
        record.to_json().stringify()
      },
    )
  }
  let first = job_history_page(root, Map([]), 0, [])
  assert_eq(first.jobs.length(), 100)
  assert_eq(first.jobs[0].job.id, "bg-101")
  assert_eq(first.jobs[99].job.id, "bg-2")
  assert_eq(first.next_offset, Some(100))
  assert_true(first.errors.is_empty())
  let second = job_history_page(root, Map([]), 100, [])
  assert_true(second.jobs.is_empty())
  assert_true(second.next_offset is None)
  assert_eq(second.errors.length(), 1)
  assert_true(second.errors[0].contains("bg-1"))
  // Selection is refreshed independently of the visible history page, and a
  // live snapshot remains usable even if its metadata write failed.
  let terminal = {
    ..job_record_fixture(),
    state: Stopped("user"),
    revision: 3,
  }
  let selected = selected_job_view(
    root,
    Map([("gen-1/bg-1", terminal)]),
    "gen-1",
    "bg-1",
  )
  assert_eq(selected.job, terminal)
  assert_false(selected.controllable)
  // One malformed runtime entry produces one actionable diagnostic.
  // Use an otherwise empty root so pagination cannot hide a second error.
  let broken_root = @fs.tmpdir(prefix="job-broken-runtime-")
  defer @fs.remove(broken_root, recursive=true)
  @fs.write_text("\{broken_root}/stray-file", "not a runtime directory")
  let broken = job_history_page(broken_root, Map([]), 0, [])
  assert_eq(broken.errors.length(), 1)
  assert_true(broken.errors[0].contains("stray-file"))
  // Damaged or missing storage must not hide an authoritative live execution.
  let displaced = { ..job_record_fixture(), generation: "stray-file", }
  let missing = { ..job_record_fixture(), generation: "missing-generation", }
  let active = job_history_page(
    broken_root,
    Map([("stray-file/bg-1", displaced), ("missing-generation/bg-1", missing)]),
    0,
    [],
  )
  assert_eq(active.jobs.length(), 2)
  assert_true(
    active.jobs.any(view => view.job == displaced && view.controllable),
  )
  assert_true(active.jobs.any(view => view.job == missing && view.controllable))
  assert_false(active.errors.is_empty())
}

///|
#cfg(not(platform="windows"))
async test "owner lock inspection failures preserve durable and live jobs" {
  let root = @fs.tmpdir(prefix="job-owner-inspection-")
  defer @fs.remove(root, recursive=true)
  @fs.mkdir("\{root}/gen-1")
  let record = job_record_fixture()
  @fs.write_text("\{root}/gen-1/bg-1.json", record.to_json().stringify())
  // A symlink loop produces a non-ENOENT stat failure even when run as root.
  @fs.symlink(target="owner.lock", "\{root}/gen-1/owner.lock")
  let durable = job_history_page(root, Map([]), 0, [])
  assert_eq(durable.jobs.length(), 1)
  assert_true(durable.jobs[0].job.state is Running)
  assert_true(durable.jobs[0].error is Some(_))
  assert_eq(durable.errors.length(), 1)
  let live = job_history_page(root, Map([("gen-1/bg-1", record)]), 0, [])
  assert_eq(live.jobs.length(), 1)
  assert_true(live.jobs[0].controllable)
  assert_eq(live.errors.length(), 1)
}

///|
test "log cursors reject UTF8 continuation boundaries and invalid trailing leads" {
  for bytes in [b"\x80", b"a\xc0", b"a\xff"] {
    try job_utf8_window(bytes, false) catch {
      _ => ()
    } noraise {
      _ => fail("invalid bytes must not produce a nonadvancing cursor")
    }
  }
  assert_eq(job_utf8_window(b"a\xf0\x9f", false), (0, 1))
}

///|
#cfg(platform="windows")
test "job ownership paths normalize Windows joins and engine roots equally" {
  let native = @pathx.Path("C:\\workspace\\.openseek").resolve()
  assert_eq(
    jobs_store_path(native, "s-1"),
    "C:/workspace/.openseek/sessions/s-1/jobs",
  )
  assert_eq(
    jobs_store_path(native, "s-1"),
    jobs_store_path(native.normalize(), "s-1"),
  )
}

///|
#cfg(not(platform="windows"))
test "job ownership paths normalize POSIX roots and joins equally" {
  let root = @pathx.Path("/workspace/./.openseek").resolve()
  assert_eq(
    jobs_store_path(root, "s-1"),
    "/workspace/.openseek/sessions/s-1/jobs",
  )
  assert_eq(
    jobs_store_path(root, "s-1"),
    jobs_store_path(root.normalize(), "s-1"),
  )
}

///|
async test "a tail at byte zero rejects corrupt leading UTF8 instead of hiding it" {
  let root = @fs.tmpdir(prefix="job-invalid-tail-")
  defer @fs.remove(root, recursive=true)
  let path = "\{root}/output"
  @fs.write_binary(path, b"\x80a")
  try read_job_page(path, None, 65536) catch {
    _ => ()
  } noraise {
    _ => fail("invalid leading UTF8 must remain visible as a read error")
  }
}

///|
async test "stop confirmation distinguishes settled from still awaiting completion" {
  let reply : @async.Queue[@wire.Event] = Queue(kind=Unbounded)
  let event : @wire.Event = JobStopResult(
    request_id="stop",
    generation="gen",
    job_id="bg-1",
    outcome=Stopped,
  )
  reply.put(event)
  assert_eq(await_job_settlement(reply, timeout_ms=10), event)
  try await_job_settlement(reply, timeout_ms=1) catch {
    EngineError(message) =>
      assert_true(
        message.contains("Stop was delivered") &&
        message.contains("not confirmed"),
      )
    error => fail("unexpected error: \{error}")
  } noraise {
    _ => fail("an unconfirmed stop cannot be reported as settled")
  }
}

///|
#cfg(not(platform="windows"))
async test "correlated job replies reach their waiter but never the stream sink" {
  let manager = new_engine_manager("/bin/sh")
  let emitted : Array[EngineEvent] = []
  let sink = EventSink(event => emitted.push(event))
  @async.with_task_group(group => {
    let snapshot : @wire.Event = JobsSnapshot(request_id="private", jobs=[])
    let stopped : @wire.Event = JobStopResult(
      request_id="late",
      generation="g",
      job_id="bg-1",
      outcome=Stopped,
    )
    let process = @process.spawn(
      group,
      "/bin/echo",
      [snapshot.to_json().stringify() + "\n" + stopped.to_json().stringify()],
      stdin=FeedFromParent,
      stdout=Collect,
    )
    let writer = process.stdin
    let reader = process.stdout
    let engine = test_serve_engine(
      "reply-test",
      writer,
      process,
      sink,
      phase=Idle(last_run=None),
    )
    let reply : @async.Queue[@wire.Event] = Queue(kind=Unbounded)
    engine.job_requests["private"] = reply
    ignore(engine.consume(manager, reader))
    assert_eq(reply.get(), snapshot)
    assert_true(emitted.is_empty())
  })
}

///|
async test "UUIDv7 history preserves newest-first bounded pages across terminal updates" {
  let root = @fs.tmpdir(prefix="job-uuid-pages-")
  defer @fs.remove(root, recursive=true)
  @fs.mkdir("\{root}/gen-1")
  @fs.write_text("\{root}/gen-1/owner.lock", "")
  let ids : Array[String] = []
  for index in 0..<101 {
    let hex = index.to_string(radix=16)
    let id = "0194e3c1-" +
      "0".repeat(4 - hex.length()) +
      hex +
      "-7abc-8def-0123456789ab"
    // Mix persisted hexadecimal IDs with compact IDs, crossing Base64's
    // non-lexical alphabet boundaries while retaining UUID creation order.
    let id = if index % 2 == 0 {
      @base64.encode(@x_uuid.from_hex(id).to_bytes(), padding=false)
      .replace_all(old="+", new="-")
      .replace_all(old="/", new="_")
    } else {
      id
    }
    ids.push(id)
    let record = { ..job_record_fixture(), id, state: Exited(0), }
    @fs.write_text(
      "\{root}/gen-1/\{@wire.job_storage_name(id)}.json",
      record.to_json().stringify(),
    )
  }
  // An out-of-page corrupt file must not get decoded until its page is read.
  @fs.write_text("\{root}/gen-1/\{@wire.job_storage_name(ids[0])}.json", "{}")
  let errors : Array[String] = []
  let first = job_history_page(root, Map([]), 0, errors)
  assert_eq(errors, [])
  assert_eq(first.jobs.length(), 100)
  assert_eq(first.jobs[0].job.id, ids[100])
  assert_eq(first.jobs[99].job.id, ids[1])
  assert_eq(first.next_offset, Some(100))
  let updated = {
    ..job_record_fixture(),
    id: ids[1],
    state: Exited(7),
    revision: 2,
  }
  @fs.write_text(
    "\{root}/gen-1/\{@wire.job_storage_name(ids[1])}.json",
    updated.to_json().stringify(),
  )
  let refreshed = job_history_page(root, Map([]), 0, [])
  assert_eq(
    refreshed.jobs.map(view => view.job.id),
    first.jobs.map(view => view.job.id),
  )
  assert_eq(refreshed.jobs[99].job.state, Exited(7))
  let second = job_history_page(root, Map([]), 100, errors)
  assert_eq(second.next_offset, None)
  assert_eq(errors.length(), 1)
  assert_true(errors[0].contains(ids[0]))
}

///|
async test "the first page lists every running job and paging never skips one" {
  let root = @fs.tmpdir(prefix="job-history-running-")
  defer @fs.remove(root, recursive=true)
  @fs.mkdir("\{root}/gen-1")
  @fs.write_text("\{root}/gen-1/owner.lock", "")
  for index in 1..<=250 {
    let record = {
      ..job_record_fixture(),
      id: "bg-\{index}",
      state: Exited(0),
    }
    @fs.write_text(
      "\{root}/gen-1/bg-\{index}.json",
      record.to_json().stringify(),
    )
  }
  // bg-1 and bg-120 still run behind 100 or more newer finished jobs, bg-249
  // runs among the newest, and bg-250 has finished in the live engine.
  let live : Map[String, @wire.JobRecord] = Map([])
  for index in [1, 120, 249] {
    live["gen-1/bg-\{index}"] = { ..job_record_fixture(), id: "bg-\{index}", }
  }
  live["gen-1/bg-250"] = {
    ..job_record_fixture(),
    id: "bg-250",
    state: Exited(0),
  }
  let first = job_history_page(root, live, 0, [])
  assert_eq(first.jobs[:3].to_owned().map(view => view.job.id), [
    "bg-249", "bg-120", "bg-1",
  ])
  assert_true(first.jobs[:3].all(view => view.controllable))
  assert_eq(first.jobs[3].job.id, "bg-250")
  assert_eq(first.jobs[4].job.id, "bg-248")
  assert_eq(first.jobs.length(), 102)
  assert_eq(first.next_offset, Some(100))
  let ids = (pages : Array[@protocol.JobsListReply]) => {
    let ids : Array[String] = []
    for page in pages {
      ids.append(page.jobs.map(view => view.job.id))
    }
    ids
  }
  let second = job_history_page(root, live, 100, [])
  let third = job_history_page(root, live, 200, [])
  assert_eq(third.next_offset, None)
  let seen = ids([first, second, third])
  assert_eq(seen.length(), 250)
  assert_eq(Set::from_array(seen).length(), 250)
  // bg-1 settles before the last page: it lists again there, and no other
  // job moves out of the page it was due on.
  live["gen-1/bg-1"] = { ..job_record_fixture(), id: "bg-1", state: Exited(0), }
  let settled = job_history_page(root, live, 200, [])
  assert_eq(settled.jobs.length(), 50)
  let seen = ids([first, second, settled])
  assert_eq(seen.length(), 251)
  assert_eq(Set::from_array(seen).length(), 250)
  // The first page holds every running job, even more than a page of them.
  for index in 2..<=110 {
    live["gen-1/bg-\{index}"] = { ..job_record_fixture(), id: "bg-\{index}", }
  }
  let crowded = job_history_page(root, live, 0, [])
  assert_true(crowded.jobs[:111].all(view => view.controllable))
  assert_eq(crowded.jobs.length(), 111 + 99)
}
