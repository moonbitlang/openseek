///|
async test "ParsedSessionCache handles append, cache hit, and reset transitions" {
  let cache = @trajectory_service.ParsedSessionCache::new(max_entries=4)
  let line1 = @utf8.encode(
    "{\"sequence\":1,\"ts\":100,\"item\":{\"kind\":\"user\",\"payload\":{\"content\":[{\"type\":\"text\",\"text\":\"first\"}]}}}\n",
  )
  let line2 = @utf8.encode(
    "{\"sequence\":2,\"ts\":200,\"item\":{\"kind\":\"terminal\",\"payload\":{\"kind\":\"finished\",\"message\":\"done\"}}}\n",
  )
  let mut loads = 0
  let s1 = cache.load_with_reader("k", 10L, 0, line1.length().to_int64(), (
    _,
    _,
    _,
  ) => {
    loads += 1
    Reset(line1)
  })
  assert_eq(loads, 1)
  assert_eq(s1.parsed.events.length(), 1)
  // Same stamp + size skips reader altogether.
  let s1_hit = cache.load_with_reader("k", 10L, 0, line1.length().to_int64(), (
    _,
    _,
    _,
  ) => {
    loads += 1
    Reset(b"")
  })
  assert_eq(loads, 1)
  assert_eq(s1_hit.parsed.events.length(), 1)
  // Appended tail advances incrementally.
  let s2 = cache.load_with_reader(
    "k",
    11L,
    0,
    (line1.length() + line2.length()).to_int64(),
    (_, _, _) => {
      loads += 1
      Append(line2)
    },
  )
  assert_eq(loads, 2)
  assert_eq(s2.parsed.events.length(), 2)
}

///|
test "files_token and utf8_window handle edge cases" {
  assert_not_eq(
    @trajectory_service.files_token([("a.jsonl", 10L, 0, 1L)]),
    @trajectory_service.files_token([("a.jsonl", 10L, 0, 2L)]),
  )
  // Continuation byte at index 0 + truncated trailing multi-byte char:
  // utf8_window(tail=true) trims both incomplete ends cleanly.
  let broken : Bytes = [
    (0x80).to_byte(),
    (0x41).to_byte(),
    (0xe4).to_byte(),
    (0xb8).to_byte(),
  ]
  let (skip, end) = @trajectory_service.utf8_window(broken, true)
  assert_eq((skip, end), (1, 2))
}

///|
async test "ParsedSessionCache falls back safely on cold Append and evicts LRU entries" {
  let cache = @trajectory_service.ParsedSessionCache::new(max_entries=2)
  let line = @utf8.encode(
    "{\"sequence\":1,\"ts\":100,\"item\":{\"kind\":\"user\",\"payload\":{\"content\":[{\"type\":\"text\",\"text\":\"alpha\"}]}}}\n",
  )
  // Cold `Append` without a prior entry must reset safely instead of panicking.
  let cold = cache.load_with_reader("k1", 10L, 0, line.length().to_int64(), (
    _,
    _,
    _,
  ) => Append(line))
  assert_eq(cold.parsed.events.length(), 1)
  ignore(
    cache.load_with_reader("k2", 10L, 0, line.length().to_int64(), (_, _, _) => {
      Reset(line)
    }),
  )
  // Touch k1 so k2 has the older `last_used` tick before k3 triggers eviction.
  ignore(
    cache.load_with_reader("k1", 10L, 0, line.length().to_int64(), (_, _, _) => {
      Reset(line)
    }),
  )
  ignore(
    cache.load_with_reader("k3", 10L, 0, line.length().to_int64(), (_, _, _) => {
      Reset(line)
    }),
  )
  assert_true(cache.entries.get("k1") is Some(_))
  assert_true(cache.entries.get("k2") is None)
  assert_true(cache.entries.get("k3") is Some(_))
}

///|
fn synthetic_live_trajectory(
  live~ : Bool,
  extra_steps~ : Int32,
) -> @trajectory.Trajectory {
  let buf = StringBuilder()
  for i in 0..<2 {
    let base = (i + 1) * 10_000
    buf.write_string(
      "{\"sequence\":\{i * 400 + 1},\"ts\":\{base},\"item\":{\"kind\":\"user\",\"payload\":{\"content\":[{\"type\":\"text\",\"text\":\"turn \{i + 1}\"}]}}}\n",
    )
    for j in 0..<extra_steps {
      let s = base + j * 10 + 1
      buf.write_string(
        "{\"sequence\":\{i * 1000 + 2 + j * 2},\"ts\":\{s},\"item\":{\"kind\":\"assistant\",\"payload\":{\"content\":\"\",\"tool_calls\":[{\"id\":\"c\{i}-\{j}\",\"name\":\"read_file\",\"arguments\":\"{}\"}]}}}\n",
      )
      buf.write_string(
        "{\"sequence\":\{i * 1000 + 3 + j * 2},\"ts\":\{s + 5},\"item\":{\"kind\":\"tool_result\",\"payload\":{\"tool_call_id\":\"c\{i}-\{j}\",\"tool_name\":\"read_file\",\"content\":[]}}}\n",
      )
    }
    if i == 0 || !live {
      let done_ts = base + extra_steps * 10 + 20
      buf.write_string(
        "{\"sequence\":\{i * 400 + 399},\"ts\":\{done_ts},\"item\":{\"kind\":\"terminal\",\"payload\":{\"kind\":\"finished\",\"message\":\"ok\"}}}\n",
      )
    }
  }
  @trajectory.build_trajectory("run", [
    { id: "run", text: buf.to_string(), title: None, },
  ])
}

///|
test "TrajectoryCache evicts LRU entries and keeps live lazy viewer summaries fresh" {
  let finished = synthetic_live_trajectory(live=false, extra_steps=420)
  let cache = @trajectory_service.TrajectoryCache::new(max_entries=2)
  ignore(cache.put("a", "t1", finished))
  ignore(cache.put("b", "t2", finished))
  assert_true(cache.get("a", "t1") is Some(_))
  assert_true(cache.get("a", "wrong") is None)
  // Inserting `c` drops `b` (older tick than refreshed `a`).
  ignore(cache.put("c", "t3", finished))
  assert_true(cache.get("a", "t1") is Some(_))
  assert_true(cache.get("b", "t2") is None)
  assert_true(cache.get("c", "t3") is Some(_))

  let cached = cache.get("a", "t1").unwrap()
  let full1 = cached.viewer_json(cursor="t1", lazy_mode=false, now_ms=50_000L)
  assert_eq(
    cached.viewer_json(cursor="t1", lazy_mode=false, now_ms=90_000L),
    full1,
  )
  let lazy1 = cached.viewer_json(cursor="t1", lazy_mode=true, now_ms=50_000L)
  assert_true(lazy1.contains("lazy_summary"))
  assert_eq(cached.turn_json("missing-turn", cursor="t1"), None)

  // A live run's lazy summary incorporates `now_ms` (e.g. open turn duration)
  // and must not freeze at the first poll timestamp.
  let live_trace = synthetic_live_trajectory(live=true, extra_steps=420)
  let live_entry = @trajectory_service.TrajectoryEntry::ephemeral(
    "live-c", live_trace,
  )
  assert_eq(live_entry.trace().root_session_id, "run")
  let live_1 = live_entry.viewer_json(
    cursor="live-c",
    lazy_mode=true,
    now_ms=40_000L,
  )
  let live_2 = live_entry.viewer_json(
    cursor="live-c",
    lazy_mode=true,
    now_ms=120_000L,
  )
  assert_not_eq(live_1, live_2)
}

///|
async test "collect_run_inputs and session_row_json assemble trees consistently" {
  let root_events = @session_log.parse_events(
    "{\"sequence\":1,\"ts\":100,\"item\":{\"kind\":\"user\",\"payload\":{\"content\":[{\"type\":\"text\",\"text\":\"root goal\\nsecond line\"}]}}}\n",
  )
  let child_events = @session_log.parse_events(
    "{\"sequence\":1,\"ts\":150,\"item\":{\"kind\":\"user\",\"payload\":{\"content\":[{\"type\":\"text\",\"text\":\"child work\"}]}}}\n",
  )
  let (logs, jobs) = @trajectory_service.collect_run_inputs(
    "r1",
    ["r1-sr-1", "r1-sc-0a1b2c3d", "other-sr-1"],
    id => {
      if id == "r1" {
        Some({
          parsed: root_events,
          child_ids: [],
          job_records: [],
          fallback_title: Some(
            "Desktop Title Override Ignored When Prompt Present",
          ),
        })
      } else if id == "r1-sr-1" {
        Some({
          parsed: child_events,
          child_ids: [],
          job_records: [
            {
              session_id: "r1-sr-1",
              job_id: "bg-1",
              started_at_ms: 160L,
              finished_at_ms: Some(180L),
              status: Succeeded,
            },
          ],
          fallback_title: None,
        })
      } else {
        None
      }
    },
  )
  assert_eq(logs.length(), 2)
  assert_eq(logs[0].title, Some("root goal"))
  assert_eq(logs[1].title, Some("child work"))
  assert_eq(jobs.length(), 1)
  let row = @trajectory.session_row_json(
    key="k0",
    id="r1-sr-1",
    root="/store",
    root_label="ws",
    run_root="r1",
    is_marker=false,
    last_active=42.0,
    first_prompt="child work",
  )
  assert_eq(row, {
    "key": "k0",
    "id": "r1-sr-1",
    "root": "/store",
    "root_label": "ws",
    "is_marker": false,
    "last_active": 42.0,
    "first_prompt": "child work",
    "run_root": "r1",
  })
}

///|
async test "job record discovery, two-page output cursoring, and job_reply_json" {
  let root = "/tmp/openseek-tsvc-test-\{@async.now()}"
  defer (@fs.remove(root, recursive=true) catch { _ => () })
  let g1 = "\{root}/jobs/gen-1"
  let g2 = "\{root}/jobs/gen-2"
  @fs.mkdir(g1, recursive=true, allow_existing=true)
  @fs.mkdir(g2, recursive=true, allow_existing=true)
  @fs.write_text(
    "\{g1}/bg-1.json",
    "{\"id\":\"bg-1\",\"generation\":\"gen-1\",\"command\":\"echo 1\",\"started_at_ms\":100,\"state\":{\"kind\":\"exited\",\"code\":0},\"output_file\":\"bg-1.out\",\"output_bytes\":10}",
  )
  @fs.write_text("\{g1}/bg-1.out", "0123456789")
  @fs.write_text(
    "\{g2}/bg-1.json",
    "{\"id\":\"bg-1\",\"generation\":\"gen-2\",\"command\":\"echo 2\",\"started_at_ms\":500,\"finished_at_ms\":550,\"state\":{\"kind\":\"exited\",\"code\":2},\"output_file\":\"bg-1.out\",\"output_bytes\":10}",
  )
  @fs.write_text("\{g2}/bg-1.out", "abcdefghij")

  let (mtime, _, size) = @trajectory_service.path_stamp("\{g2}/bg-1.out")
  assert_true(mtime is Some(_))
  assert_eq(size, 10L)

  // Start hint disambiguates gen-1 vs gen-2.
  let hits = @trajectory_service.find_job_hits(
    "\{root}/jobs",
    "bg-1",
    start=Some(105L),
  )
  assert_eq(hits[0].generation, "gen-1")
  assert_true(@trajectory_service.job_span_status(hits[0].record) is Succeeded)
  assert_true(@trajectory_service.job_span_status(hits[1].record) is Failed)

  // Two-page advancing cursor reads without duplicating bytes, and out-of-range sets stale.
  let page1 = @trajectory_service.read_output_window(
    "\{g1}/bg-1.out",
    cursor=None,
    max_bytes=6,
  ).unwrap()
  assert_eq(page1.text, "456789")
  assert_eq(page1.start_offset, 4L)
  assert_eq(page1.next_offset, 10L)
  assert_true(page1.head_omitted)
  assert_false(page1.stale)

  let page2 = @trajectory_service.read_output_window(
    "\{g1}/bg-1.out",
    cursor=Some(page1.next_offset),
    max_bytes=6,
  ).unwrap()
  assert_eq(page2.text, "")
  assert_eq(page2.next_offset, 10L)
  assert_false(page2.stale)

  let stale_page = @trajectory_service.read_output_window(
    "\{g1}/bg-1.out",
    cursor=Some(99L),
    max_bytes=6,
  ).unwrap()
  assert_true(stale_page.stale)
  assert_eq(stale_page.next_offset, 10L)

  let reply = @trajectory_service.job_reply_json(
    "\{root}/jobs",
    "bg-1",
    start=Some(490L),
    cursor=Some(0L),
    max_bytes=4,
  )
  guard reply
    is {
      "found": true,
      "job": { "generation": "gen-2", "command": "echo 2", .. },
      "output": { "text": "abcd", "next_offset": 4.0, "size": 10.0, .. },
      ..
    } else {
    fail("unexpected job_reply_json: \{reply.stringify()}")
  }
  let missing = @trajectory_service.job_reply_json("\{root}/jobs", "missing")
  assert_true(missing is { "found": false, .. })

  // Records above the old 1 MiB cap and up to `@wire.MaxJobRecordBytes` (8 MiB) must load.
  let big_pad = " ".repeat(2 * 1024 * 1024)
  @fs.write_text(
    "\{g1}/bg-big.json",
    "{\"id\":\"bg-big\",\"generation\":\"gen-1\",\"command\":\"big\",\"started_at_ms\":120,\"state\":{\"kind\":\"exited\",\"code\":0},\"pad\":\"\{big_pad}\"}",
  )
  let big_meta = @trajectory_service.read_session_job_metadata(
    "\{root}/jobs",
    "s",
  )
  assert_true(big_meta.iter().any(m => m.job_id == "bg-big"))
}

///|
test "parse_api_route and parse_open_job_query handle escaping, aliases, and invalid numbers" {
  assert_true(@trajectory_service.parse_api_route("/api/sessions") is Sessions)
  assert_true(
    @trajectory_service.parse_api_route(
      "/api/trajectory/run+1?resolve_root=1&lazy=1&expand=t1,,t2&turn=t%2F2&cursor=c%2B1",
    )
    is Trajectory(
      id="run+1",
      cursor=Some("c+1"),
      resolve_root=true,
      lazy_mode=true,
      expand=["t1", "t2"],
      turn_id=Some("t/2"),
    ),
  )
  assert_true(
    @trajectory_service.parse_api_route(
      "/api/sessions/run%2B1/jobs/bg+1?start=1000&cursor=120&offset=40&max_bytes=65536",
    )
    is SessionJob(
      key="run+1",
      job_id="bg+1",
      start_hint=Some(1000L),
      cursor=Some(120L),
      max_bytes=65536,
    ),
  )
  assert_true(
    @trajectory_service.parse_api_route(
      "/api/sessions/s1/jobs/j1?offset=40&max_bytes=0&start=-1",
    )
    is SessionJob(
      key="s1",
      job_id="j1",
      start_hint=None,
      cursor=Some(40L),
      max_bytes=65536,
    ),
  )
  assert_true(
    @trajectory_service.parse_api_route(
      "/api/sessions/s1/openseek_session-s1.jsonl",
    )
    is SessionFile(key="s1", name="openseek_session-s1.jsonl"),
  )
  assert_true(
    @trajectory_service.parse_api_route("/api/sessions/s1?known_bytes=512")
    is SessionEnvelope(key="s1", known_bytes=Some(512L)),
  )
  assert_true(
    @trajectory_service.parse_api_route("/api/unknown")
    is Unknown(path="/api/unknown"),
  )
  assert_eq(
    @trajectory_service.parse_open_job_query(
      "/api/desktop/open_job?session=s+1&job=j%2F2&start=999",
    ),
    ("s+1", "j/2", Some(999L)),
  )
}

///|
async test "serve_trajectory echoes cursor when unchanged and single-entry caches evict cleanly" {
  let log1 = @utf8.encode(
    "{\"sequence\":1,\"ts\":1000,\"item\":{\"kind\":\"user\",\"payload\":{\"content\":[{\"type\":\"text\",\"text\":\"one\"}]}}}\n{\"sequence\":2,\"ts\":1200,\"item\":{\"kind\":\"terminal\",\"payload\":{\"kind\":\"finished\",\"message\":\"done 1\"}}}\n",
  )
  let log2 = @utf8.encode(
    "{\"sequence\":1,\"ts\":2000,\"item\":{\"kind\":\"user\",\"payload\":{\"content\":[{\"type\":\"text\",\"text\":\"two\"}]}}}\n{\"sequence\":2,\"ts\":2200,\"item\":{\"kind\":\"terminal\",\"payload\":{\"kind\":\"finished\",\"message\":\"done 2\"}}}\n",
  )
  // max_entries=0 or 1 must clamp to capacity 1 and still accept multiple distinct keys.
  let parse_cache = @trajectory_service.ParsedSessionCache::new(max_entries=0)
  let traj_cache = @trajectory_service.TrajectoryCache::new(max_entries=1)
  let assemble = async fn(root_id : String, raw : Bytes) {
    let cached = parse_cache.load_with_reader(
      root_id,
      10L,
      0,
      raw.length().to_int64(),
      (_, _, _) => Reset(raw),
    )
    let (logs, jobs) = @trajectory_service.collect_run_inputs(root_id, [], id => {
      if id == root_id {
        Some({
          parsed: cached.parsed,
          child_ids: [],
          job_records: [],
          fallback_title: None,
        })
      } else {
        None
      }
    })
    Some((logs, jobs, false))
  }

  let first = @trajectory_service.serve_trajectory(
    "s1",
    "tok-1",
    traj_cache,
    "key-1",
    now_ms=() => 3000L,
    () => assemble("s1", log1),
  )
  guard first is Served(first_body) else { fail("expected initial trajectory") }
  guard @json.parse(first_body) is { "cursor": String(c1), .. } else {
    fail("missing cursor: \{first_body}")
  }
  assert_eq(c1, "tok-1")

  let unchanged = @trajectory_service.serve_trajectory(
    "s1",
    "tok-1",
    traj_cache,
    "key-1",
    cursor=c1,
    now_ms=() => 3000L,
    () => assemble("s1", log1),
  )
  guard unchanged is Served(unchanged_body) else {
    fail("expected unchanged trajectory reply")
  }
  assert_eq(
    unchanged_body,
    Json::object({
      "unchanged": Json::boolean(true),
      "cursor": Json::string(c1),
    }).stringify(),
  )

  let missing_turn = @trajectory_service.serve_trajectory(
    "s1",
    "tok-1",
    traj_cache,
    "key-1",
    turn_id="missing",
    now_ms=() => 3000L,
    () => assemble("s1", log1),
  )
  assert_true(missing_turn is NotFound(_))

  let second = @trajectory_service.serve_trajectory(
    "s2",
    "tok-2",
    traj_cache,
    "key-2",
    now_ms=() => 3000L,
    () => assemble("s2", log2),
  )
  assert_true(second is Served(_))
  // Single-entry eviction preserves active key-2 without looping.
  let third = @trajectory_service.serve_trajectory(
    "s1",
    "tok-1",
    traj_cache,
    "key-1",
    now_ms=() => 3000L,
    () => assemble("s1", log1),
  )
  assert_true(third is Served(_))
}

///|
async test "ParsedSessionCache isolates held snapshots from later in-place advance_owned appends" {
  let cache = @trajectory_service.ParsedSessionCache::new(max_entries=4)
  let line1 = @utf8.encode(
    "{\"sequence\":1,\"ts\":100,\"item\":{\"kind\":\"user\",\"payload\":{\"content\":[{\"type\":\"text\",\"text\":\"first\"}]}}}\n",
  )
  let line2 = @utf8.encode(
    "{\"sequence\":2,\"ts\":200,\"item\":{\"kind\":\"terminal\",\"payload\":{\"kind\":\"finished\",\"message\":\"done\"}}}\n",
  )
  let snap1 = cache.load_with_reader("k", 10L, 0, line1.length().to_int64(), (
    _,
    _,
    _,
  ) => Reset(line1))
  let snap2 = cache.load_with_reader(
    "k",
    11L,
    0,
    (line1.length() + line2.length()).to_int64(),
    (_, _, _) => Append(line2),
  )
  // Later incremental append must not mutate events on `snap1` held across an await.
  assert_eq(snap1.parsed.events.length(), 1)
  assert_eq(snap2.parsed.events.length(), 2)
}

///|
async test "resolve_root_session_id walks both -sr- naming and tool_result child references" {
  let root = "/tmp/openseek-tsvc-root-\{@async.now()}"
  defer (@fs.remove(root, recursive=true) catch { _ => () })
  @fs.mkdir(root, recursive=true, allow_existing=true)
  let top_path = "\{root}/top.jsonl"
  let mid_path = "\{root}/top-sr-1.jsonl"
  let custom_path = "\{root}/custom-child.jsonl"
  @fs.write_text(
    top_path, "{\"sequence\":1,\"ts\":100,\"item\":{\"kind\":\"user\",\"payload\":{\"content\":[{\"type\":\"text\",\"text\":\"root\"}]}}}\n",
  )
  @fs.write_text(
    mid_path, "{\"sequence\":1,\"ts\":150,\"item\":{\"kind\":\"tool_result\",\"payload\":{\"tool_call_id\":\"c1\",\"tool_name\":\"agent\",\"content\":[{\"type\":\"text\",\"text\":\"ok\"}],\"is_error\":false,\"data\":{\"session\":\"custom-child\"}}}}\n",
  )
  @fs.write_text(
    custom_path, "{\"sequence\":1,\"ts\":200,\"item\":{\"kind\":\"user\",\"payload\":{\"content\":[{\"type\":\"text\",\"text\":\"leaf\"}]}}}\n",
  )
  let by_id : Map[String, String] = {
    "top": top_path,
    "top-sr-1": mid_path,
    "custom-child": custom_path,
  }
  let cache = @trajectory_service.ParsedSessionCache::new(max_entries=8)
  assert_eq(
    @trajectory_service.resolve_root_session_id(cache, by_id, "custom-child"),
    "top",
  )
  assert_eq(
    @trajectory_service.resolve_root_session_id(cache, by_id, "top-sr-1"),
    "top",
  )
}
