///|
/// Blackbox tests that override the process-wide home hold this lock until restoration.
let home_env_test_lock : @async.Mutex = Mutex()

///|
fn override_host_tools_env(root : @pathx.Absolute) -> () -> Unit {
  let home = if @async.platform is Windows { "USERPROFILE" } else { "HOME" }
  let previous = [
    (home, root.to_string()),
    ("OPENSEEK_GLOBAL_SKILLS_DIR", root.join("skills").to_string()),
  ].map(entry => {
    let (name, value) = entry
    let old = @sys.get_env_var(name)
    @sys.set_env_var(name, value)
    (name, old)
  })
  () => {
    for (name, value) in previous {
      match value {
        Some(old) => @sys.set_env_var(name, old)
        None => @sys.unset_env_var(name)
      }
    }
  }
}

///|
async fn host_tools_test_workspace(root : @pathx.Absolute) -> @pathx.Absolute {
  let workspace = root.join("project")
  @fs.mkdir(workspace.to_string())
  let store = root.join(".openseek")
  @fs.mkdir(store.to_string())
  // Start after first-launch setup so the host leaves the real Documents folder alone.
  let registry : Json = {
    "initialized": true,
    "workspaces": [Json(workspace.to_string())],
  }
  @fs.write_text(
    store.join("workspaces.json").to_string(),
    registry.stringify(),
  )
  workspace
}

///|
fn host_tools_test_state(host_mcp : @mcp.Server) -> @api.ApiState {
  ApiState(engine="unused", host_mcp~)
}

///|
async test "host MCP attaches only to its caller and preserves concurrent artifacts" {
  home_env_test_lock.acquire()
  defer home_env_test_lock.release()
  let root = @pathx.Path(
    @fs.realpath(@fs.tmpdir(prefix="seekmoon-pr-artifacts-")),
  ).resolve()
  defer @fs.remove(root.to_string(), recursive=true)
  let restore_env = override_host_tools_env(root)
  defer restore_env()
  let workspace = host_tools_test_workspace(root)
  for session in ["one", "two"] {
    let dir = workspace.join(".openseek/sessions").join(session)
    @fs.mkdir(dir.to_string(), recursive=true)
    @fs.write_text(
      dir.join("openseek_session-\{session}.jsonl").to_string(),
      "{\"version\":1,\"id\":\"\{session}\",\"system_prompt\":\"\"}\n",
    )
  }
  let server = @mcp.Server([], version="test")
  let state = host_tools_test_state(server)
  let notifications : @async.Queue[@protocol.Notification] = Queue(
    kind=Blocking(16),
  )
  let subscription = state.subscribe(
    notifications,
    map=value => {
      if value is SessionArtifactsChanged(_) {
        Some(value)
      } else {
        None
      }
    },
    on_lag=sub => sub.close(),
  )
  defer subscription.close()
  @async.with_task_group(group => {
    state.start_services(group)
    let grant = server.grant("one")
    let connection = @streamhttp.connect(
      group,
      url=server.url(),
      headers={ "Authorization": "Bearer " + grant.get(@mcp.TokenEnv).unwrap() },
      client_name="test",
      client_version="test",
    )
    defer connection.shutdown()
    let client = connection.client()
    let first : Json = {
      "type": "pull_request",
      "url": "https://github.com/o/r/pull/1",
    }
    let branch : Json = {
      "type": "branch",
      "url": "https://github.com/o/r/tree/topic",
    }
    let second : Json = {
      "type": "pull_request",
      "url": "https://github.com/o/r/pull/2",
    }
    assert_false(
      client.call_tool(name="artifacts_attach", arguments=first).is_error,
    )
    // Repeating attach is idempotent; it never replaces earlier artifacts.
    assert_false(
      client.call_tool(name="artifacts_attach", arguments=first).is_error,
    )
    assert_false(
      client.call_tool(name="artifacts_attach", arguments=branch).is_error,
    )
    let workspaces = state.manager().workspaces()
    let snapshot = @session_store.list_artifacts("one", workspaces~)
    assert_eq(snapshot.artifacts.length(), 2)
    assert_eq(
      @session_store.list_artifacts("two", workspaces~).artifacts.length(),
      0,
    )
    guard notifications.try_get() is Some(changed) else {
      fail("no notification after attach")
    }
    assert_eq(changed.wire_name(), "session.artifacts_changed")
    while notifications.try_get() is Some(_) {

    }
    for
      invalid in [
        Json::empty_object(),
        { "artifacts": [] },
        { "url": "https://github.com/o/r/pull/2" },
        { "type": "file", "url": "https://github.com/o/r/pull/2" },
        { "type": "pull_request", "url": "javascript:alert(1)" },
        {
          "type": "pull_request",
          "url": "https://github.com/o/r/pull/2",
          "session": "two",
        },
      ] {
      assert_true(
        client.call_tool(name="artifacts_attach", arguments=invalid).is_error,
      )
      assert_true(@session_store.list_artifacts("one", workspaces~) == snapshot)
      assert_true(notifications.try_get() is None)
    }
    // Neither detach nor the previous replacement tool is exposed to agents.
    for name in ["artifacts_detach", "artifacts_bind", "session_pr_bind"] {
      try client.call_tool(name~, arguments=first) catch {
        _ => ()
      } noraise {
        result => assert_true(result.is_error)
      }
    }
    let restarted = @api.ApiState(engine="unused")
    assert_true(@session_store.list_artifacts("one", workspaces~) == snapshot)
    assert_false(
      client.call_tool(name="artifacts_attach", arguments=second).is_error,
    )
    let listed = client.call_tool(name="artifacts_list", arguments={})
    let expected : @protocol.SessionArtifacts = @json.from_json({
      "artifacts": [first, branch, second],
    })
    assert_eq(@json.parse(listed.render_text()), expected.to_json())
    // UI removal targets one typed artifact without losing another attachment.
    let first_artifact : @protocol.SessionArtifact = @json.from_json(first)
    let after_remove = @engine.session_artifacts_update(
      state.manager(),
      "one",
      update=current => current.without(first_artifact),
      on_committed=_ => (),
    )
    assert_eq(after_remove.artifacts.length(), 2)
    assert_true(after_remove.artifacts.contains(@json.from_json(second)))
    // Separate managers serialize append against the latest stored snapshot.
    let third : @protocol.SessionArtifact = @json.from_json({
      "type": "pull_request",
      "url": "https://github.com/o/r/pull/3",
    })
    let fourth : @protocol.SessionArtifact = @json.from_json({
      "type": "branch",
      "url": "https://github.com/o/r/tree/four",
    })
    let left = group.spawn(() => {
      @engine.session_artifacts_update(
        state.manager(),
        "one",
        update=current => current.attach(third),
        on_committed=_ => (),
      )
    })
    let right = group.spawn(() => {
      @engine.session_artifacts_update(
        restarted.manager(),
        "one",
        update=current => current.attach(fourth),
        on_committed=_ => (),
      )
    })
    ignore(left.wait())
    ignore(right.wait())
    let concurrent = @session_store.list_artifacts("one", workspaces~)
    assert_eq(concurrent.artifacts.length(), 4)
    assert_true(
      concurrent.artifacts.contains(third) &&
      concurrent.artifacts.contains(fourth),
    )
    // The sidecar follows archive/restore; stale grants cannot recreate it.
    let two = expected
    ignore(
      @engine.session_artifacts_update(
        state.manager(),
        "two",
        update=_ => two,
        on_committed=_ => (),
      ),
    )
    let actor = @engine.new_engine_actor("unused")
    let ready : @async.Queue[Unit] = Queue(kind=Blocking(1))
    group.spawn_bg(no_wait=true, () => {
      actor.run(
        EventSink(event => {
          if event is Connected(_) {
            ignore(ready.try_put(()) catch { _ => false })
          }
        }),
        _ => (),
      )
    })
    @async.with_timeout(3000, () => ready.get())
    assert_true(
      @engine.archive_session(actor.manager(), "two", (_, _) => ())
      is Archived(_),
    )
    assert_true(
      @fs.exists(
        workspace
        .join(".openseek/archived/sessions/two/artifacts.json")
        .to_string(),
      ),
    )
    try
      @engine.session_artifacts_update(
        state.manager(),
        "two",
        update=_ => two,
        on_committed=_ => (),
      )
    catch {
      _ => ()
    } noraise {
      _ => fail("an archived session was recreated")
    }
    ignore(@engine.unarchive_session(actor.manager(), "two", (_, _) => ()))
    assert_true(@session_store.list_artifacts("two", workspaces~) == two)
    // Hold the cross-host archive commit boundary while a second manager
    // starts an attach. Move the record under that lock, as archive does, then
    // let the writer resume: it must revalidate before creating any sidecar.
    let live = workspace.join(".openseek/sessions/two")
    let archived = workspace.join(".openseek/archived/sessions/two")
    let pending = {
      let shared = @fsx.FileLock::acquire(
        workspace.join(".openseek/archived").to_path(),
      )
      defer shared.release()
      let mut completed = false
      let pending = group.spawn(() => {
        let refused = try {
          ignore(
            @engine.session_artifacts_update(
              state.manager(),
              "two",
              update=_ => two,
              on_committed=_ => (),
            ),
          )
          false
        } catch {
          @engine.EngineError(_) => true
          error => raise error
        }
        completed = true
        refused
      })
      @async.sleep(100)
      assert_false(completed)
      @fs.rename(live.to_string(), archived.to_string())
      pending
    }
    assert_true(@async.with_timeout(3000, () => pending.wait()))
    assert_false(@fs.exists(live.to_string()))
    ignore(@engine.unarchive_session(actor.manager(), "two", (_, _) => ()))
    assert_true(@session_store.list_artifacts("two", workspaces~) == two)
    // I/O failure must not masquerade as an empty list.
    let file = workspace.join(".openseek/sessions/one/artifacts.json")
    @fs.remove(file.to_string())
    @fs.mkdir(file.to_string())
    assert_true(client.call_tool(name="artifacts_list", arguments={}).is_error)
    assert_true(
      client.call_tool(name="artifacts_attach", arguments=second).is_error,
    )
    group.return_immediately()
  })
}
