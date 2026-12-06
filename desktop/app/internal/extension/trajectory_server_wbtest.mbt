///|
fn dummy_target(
  session : String,
  root_dir : String,
  title~ : String = "",
) -> @engine.TrajectoryTarget raise {
  {
    session,
    workspace: @pathx.Absolute::parse_resource_path(root_dir),
    root: @pathx.Absolute::parse_resource_path("\{root_dir}/.openseek"),
    title,
    archived: false,
  }
}

///|
fn make_http_request(
  meth~ : @http.RequestMethod = Get,
  path : String,
  headers : Map[String, String],
) -> @http.Request {
  let converted : Map[@http.CaseInsensitiveString, String] = Map([])
  for k, v in headers {
    converted[CaseInsensitiveString(k)] = v
  }
  { meth, path, headers: converted, }
}

///|
test "open_job query parser and watch script injector handle edge inputs" {
  assert_eq(
    @engine.parse_open_job_query(
      "/api/desktop/open_job?session=run+1&job=bg%2B2&start=1500",
    ),
    ("run+1", "bg+2", Some(1500L)),
  )
  assert_eq(
    @engine.parse_open_job_query("/api/desktop/open_job?session=s1&start=-5"),
    ("s1", "", None),
  )
  assert_eq(
    @engine.parse_open_job_query("/api/desktop/open_job"),
    ("", "", None),
  )

  let injected = inject_watch_interval(
    "<html><head><title>v</title></head><body>ok</body></html>", 1500,
  )
  assert_true(
    injected.contains(
      "<script>window.__OPENSEEK_WATCH_MS__ = 1500;window.__OPENSEEK_DESKTOP_JOBS__ = true;</script>\n</head>",
    ),
  )
  let fallback = inject_watch_interval("<div>plain</div>", 2000)
  assert_true(
    fallback.has_prefix("<script>window.__OPENSEEK_WATCH_MS__ = 2000;"),
  )
  assert_true(fallback.has_suffix("<div>plain</div>"))
}

///|
async test "open_session_trajectory rejects unresolvable workspace target with HostError" {
  try {
    ignore(
      open_session_trajectory(ApiState(engine="unused"), {
        session: "missing-session",
        workspace: "/nonexistent/openseek-ws",
        title: "Missing",
        archived: false,
        job_id: None,
        job_started_at_ms: None,
      }),
    )
    fail("expected HostError from open_session_trajectory")
  } catch {
    @host.HostError(msg) =>
      assert_true(msg.contains("could not resolve trajectory target"))
    err => fail("unexpected error: \{err}")
  }
}

///|
async test "TrajectoryServer target registration evicts oldest at 16 and keeps latest on top" {
  @async.with_task_group(group => {
    ignore(group)
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    defer server.close()
    let instance : TrajectoryServer = {
      server,
      state: ApiState(engine="unused"),
      views: BrowserViews(),
      targets: [],
      assets: None,
      alive: true,
    }
    for i in 0..<18 {
      instance.register(dummy_target("run-\{i}", "/tmp/ws-\{i}"))
    }
    assert_eq(instance.targets.length(), 16)
    // run-0 and run-1 were evicted FIFO; run-2..run-17 remain.
    assert_true(instance.target_for_session("run-0") is None)
    assert_true(instance.target_for_session("run-1") is None)
    assert_true(instance.target_for_session("run-2") is Some(_))
    assert_true(instance.target_for_session("run-2-sr-1") is Some(_))
    // Re-registering an earlier target promotes it to latest-wins.
    instance.register(dummy_target("run-2", "/tmp/ws-2", title="promoted"))
    assert_eq(instance.latest_target().map(t => t.title), Some("promoted"))
    // Pathological >9-digit sub-runs and side-chats must not join `in_run`.
    assert_true(instance.target_for_session("run-2-sr-1234567890") is None)
    assert_true(instance.target_for_session("run-2-sc-0a1b2c3d") is None)

    let port = instance.port()
    assert_true(
      instance.request_allowed(
        make_http_request("/", { "host": "127.0.0.1:\{port}" }),
      ),
    )
    assert_true(
      instance.request_allowed(
        make_http_request("/", {
          "host": "127.0.0.1:\{port}",
          "origin": "http://127.0.0.1:\{port}",
        }),
      ),
    )
    assert_false(instance.request_allowed(make_http_request("/", Map([]))))
    assert_false(
      instance.request_allowed(
        make_http_request("/", { "host": "evil.example:\{port}" }),
      ),
    )
    assert_false(
      instance.request_allowed(
        make_http_request("/", {
          "host": "127.0.0.1:\{port}",
          "origin": "http://evil.example",
        }),
      ),
    )
  })
}

///|
async test "start_trajectory_server clears active singleton when its loop stops" {
  let seen : Ref[TrajectoryServer?] = Ref(None)
  try
    @core_async.with_task_group() <| group => {
      start_trajectory_server(group, ApiState(engine="unused"), BrowserViews())
      match active_trajectory_server.val {
        Some(srv) => {
          assert_true(srv.alive)
          seen.val = Some(srv)
        }
        None => fail("expected active_trajectory_server to be registered")
      }
      fail("stop server loop")
    }
  catch {
    _ => ()
  }
  match seen.val {
    Some(srv) => assert_false(srv.alive)
    None => ()
  }
  assert_true(active_trajectory_server.val is None)
}

///|
async test "TrajectoryServer HTTP routing enforces CSRF, serves live trajectories, lazy turns, jobs, and open_job" {
  let base_dir = "/tmp/openseek-tsrv-test-\{@async.now()}"
  let store_dir = "\{base_dir}/.openseek"
  let sess_dir = "\{store_dir}/sessions/run-1"
  let job_dir = "\{sess_dir}/jobs/gen-1"
  @fs.mkdir(job_dir, permission=0o755, recursive=true)
  defer (@fs.rmdir(base_dir, recursive=true) catch { _ => () })

  // Two turns with enough steps to exercise both full and `?lazy=1` / `?turn=`.
  let events_text =
    #|{"sequence":1,"ts":1000,"item":{"kind":"user","payload":{"content":[{"type":"text","text":"investigate latency"}]}}}
    #|{"sequence":2,"ts":1100,"item":{"kind":"assistant","payload":{"content":"step 1","started_at_ms":1020,"first_token_at_ms":1050}}}
    #|{"sequence":3,"ts":1500,"item":{"kind":"terminal","payload":{"kind":"finished","message":"ok"}}}
    #|{"sequence":4,"ts":5000,"item":{"kind":"user","payload":{"content":[{"type":"text","text":"follow up"}]}}}
    #|{"sequence":5,"ts":5100,"item":{"kind":"assistant","payload":{"content":"step 2"}}}
    #|{"sequence":6,"ts":5200,"item":{"kind":"terminal","payload":{"kind":"finished","message":"done"}}}
    #|
  @fs.write_file(
    "\{sess_dir}/openseek_session-run-1.jsonl",
    events_text,
    create_mode=CreateOrTruncate,
  )
  @fs.write_file(
    "\{job_dir}/bg-1.out",
    "line 1\nline 2\n",
    create_mode=CreateOrTruncate,
  )
  @fs.write_file(
    "\{job_dir}/bg-1.json",
    "{\"id\":\"bg-1\",\"generation\":\"gen-1\",\"command\":\"echo hi\",\"started_at_ms\":1000,\"finished_at_ms\":1400,\"state\":{\"kind\":\"exited\",\"code\":0},\"output_file\":\"bg-1.out\",\"output_bytes\":14}",
    create_mode=CreateOrTruncate,
  )

  @async.with_timeout(10000, () => {
    @async.with_task_group(group => {
      let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
      let views = BrowserViews()
      let events_emitted : Array[@protocol.BrowserEventPayload] = []
      views.page_connected = true
      views.notify = Some(ev => events_emitted.push(ev))
      let instance : TrajectoryServer = {
        server,
        state: ApiState(engine="unused"),
        views,
        targets: [],
        assets: None,
        alive: true,
      }
      group.spawn_bg(no_wait=true, () => {
        defer server.close()
        server.run_forever((req, _, conn) => instance.handle(req, conn))
      })
      let base = instance.origin()

      // 1. CSRF & method checks + 500 when no built assets are packaged + 404 unknown.
      let (forbidden, _) = @http.get("\{base}/", headers={
        "Origin": "http://evil.example",
      })
      assert_eq(forbidden.code, 403)
      let (method_err, _) = @http.post("\{base}/api/sessions", "")
      assert_eq(method_err.code, 405)
      let (missing_assets, _) = @http.get("\{base}/")
      assert_eq(missing_assets.code, 500)
      let (unknown_route, _) = @http.get("\{base}/does/not/exist")
      assert_eq(unknown_route.code, 404)

      // 2. HTML shell injection & bundle headers + empty `/api/sessions` + 404 trajectory.
      instance.assets = Some(
        (
          "<html><head><title>v</title></head><body>ok</body></html>", "window.__TEST_BUNDLE__=1;",
        ),
      )
      let (html_res, html_body) = @http.get("\{base}/")
      assert_eq(html_res.code, 200)
      assert_true(html_body.text().contains("__OPENSEEK_WATCH_MS__ = 2000"))
      assert_true(html_body.text().contains("__OPENSEEK_DESKTOP_JOBS__ = true"))
      let (js_res, js_body) = @http.get("\{base}/viz_app.js")
      assert_eq(js_res.code, 200)
      assert_eq(js_body.text(), "window.__TEST_BUNDLE__=1;")
      let (empty_sess, empty_body) = @http.get("\{base}/api/sessions")
      assert_eq(empty_sess.code, 200)
      assert_eq(empty_body.text(), "[]")
      let (unreg_traj, _) = @http.get("\{base}/api/trajectory/run-1")
      assert_eq(unreg_traj.code, 404)

      // 3. Register target and exercise `/api/sessions`, `/api/trajectory/<id>`, `?turn=`,
      //    `/api/sessions/<id>`, `/api/sessions/<id>/jobs/<job>` cursor vs offset, and `open_job`.
      instance.register(dummy_target("run-1", base_dir, title="Run One"))
      let (sess_res, sess_body) = @http.get("\{base}/api/sessions")
      assert_eq(sess_res.code, 200)
      guard @json.parse(sess_body.text()) is Array([row]) &&
        row
        is {
          "id": "run-1",
          "is_marker": false,
          "first_prompt": "investigate latency",
          "run_root": "run-1",
          ..
        } else {
        fail("unexpected /api/sessions payload: \{sess_body.text()}")
      }
      let (traj_res, traj_body) = @http.get("\{base}/api/trajectory/run-1")
      assert_eq(traj_res.code, 200)
      guard @json.parse(traj_body.text())
        is {
          "cursor": String(cursor),
          "root_session_id": "run-1",
          "spans": Array(spans),
          ..
        } else {
        fail("unexpected /api/trajectory payload: \{traj_body.text()}")
      }
      let (_, poll_body) = @http.get(
        "\{base}/api/trajectory/run-1?cursor=\{@uri.encode_component(cursor)}",
      )
      guard (@json.parse(poll_body.text()) : Json)
        is { "unchanged": true, "cursor": String(unchanged_cursor), .. } else {
        fail("unexpected unchanged poll payload: \{poll_body.text()}")
      }
      assert_eq(unchanged_cursor, cursor)

      let mut first_turn_id = ""
      for s in spans {
        if s is { "kind": "turn", "id": String(tid), .. } {
          first_turn_id = tid
          break
        }
      }
      assert_true(!first_turn_id.is_empty())
      let (turn_res, turn_body) = @http.get(
        "\{base}/api/trajectory/run-1?turn=\{@uri.encode_component(first_turn_id)}",
      )
      assert_eq(turn_res.code, 200)
      assert_true(turn_body.text().contains("\"turn_id\":\"\{first_turn_id}\""))
      let (missing_turn, _) = @http.get(
        "\{base}/api/trajectory/run-1?turn=missing",
      )
      assert_eq(missing_turn.code, 404)

      // Job log paging with `cursor=` vs `offset=` alias must advance without duplicates.
      let (j1_res, j1_body) = @http.get(
        "\{base}/api/sessions/run-1/jobs/bg-1?start=1000&cursor=0&max_bytes=7",
      )
      assert_eq(j1_res.code, 200)
      guard @json.parse(j1_body.text())
        is {
          "found": true,
          "output": { "text": "line 1\n", "next_offset": 7.0, .. },
          ..
        } else {
        fail("unexpected page 1 job reply: \{j1_body.text()}")
      }
      let (_, j2_body) = @http.get(
        "\{base}/api/sessions/run-1/jobs/bg-1?start=1000&cursor=7&max_bytes=64",
      )
      guard @json.parse(j2_body.text())
        is {
          "found": true,
          "output": { "text": "line 2\n", "next_offset": 14.0, .. },
          ..
        } else {
        fail("unexpected page 2 job reply: \{j2_body.text()}")
      }
      let (_, j_alias_body) = @http.get(
        "\{base}/api/sessions/run-1/jobs/bg-1?offset=7&max_bytes=64",
      )
      assert_true(j_alias_body.text().contains("\"text\":\"line 2\\n\""))

      // Native desktop job jump endpoint resolves generation and emits JobRequested.
      let (open_res, open_body) = @http.get(
        "\{base}/api/desktop/open_job?session=run-1&job=bg-1&start=1000",
      )
      assert_eq(open_res.code, 200)
      assert_eq(open_body.text(), "{\"ok\":true}")
      assert_true(
        events_emitted
        .iter()
        .any(ev => {
          ev is JobRequested(session="run-1", job="bg-1", generation="gen-1")
        }),
      )

      // Missing job records return found: false without emitting JobRequested.
      let before_miss = events_emitted.length()
      let (miss_res, miss_body) = @http.get(
        "\{base}/api/desktop/open_job?session=run-1&job=no-such-job",
      )
      assert_eq(miss_res.code, 200)
      guard @json.parse(miss_body.text()) is { "ok": False, "found": False, .. } else {
        fail(
          "expected ok:false, found:false for missing job: \{miss_body.text()}",
        )
      }
      assert_eq(events_emitted.length(), before_miss)

      // Literal `+` in session IDs must not be mangled into spaces, while `%2B` decodes.
      let plus_sess_dir = "\{store_dir}/sessions/run+1"
      @fs.mkdir(plus_sess_dir, permission=0o755, recursive=true)
      @fs.write_file(
        "\{plus_sess_dir}/openseek_session-run+1.jsonl",
        events_text,
        create_mode=CreateOrTruncate,
      )
      instance.register(dummy_target("run+1", base_dir, title="Run Plus"))
      let (lit_plus_res, _) = @http.get("\{base}/api/trajectory/run+1")
      assert_eq(lit_plus_res.code, 200)
      let (enc_plus_res, _) = @http.get("\{base}/api/trajectory/run%2B1")
      assert_eq(enc_plus_res.code, 200)
      group.return_immediately(())
    })
  })
}
