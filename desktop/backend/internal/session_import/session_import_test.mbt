///|
fn dataset(events? : String) -> String {
  let session = @agent_session.Session(
    SessionId("original"),
    system_prompt="old workspace",
  ).append(User(UserMessage(Content([Text("Hello from imported history")]))))
  let header : @log.SessionFileHeader = {
    id: "original",
    system_prompt: "old workspace",
  }
  let text = StringBuilder()
  text.write_string(ToJson::to_json(header).stringify() + "\n")
  for event in session.events() {
    text.write_string(ToJson::to_json(event).stringify() + "\n")
  }
  let events = events.unwrap_or(text.to_string())
  @viz_export.StandaloneExport("", "").json([
    @viz_export.Session(
      key="session-0",
      id="original",
      root="/original/workspace/.openseek",
      root_label="old",
      is_marker=true,
      last_active=None,
      first_prompt="Imported test",
      events~,
    ),
    @viz_export.Session(
      key="session-1",
      id="original-sr-1",
      root="/original/workspace/.openseek",
      root_label="old",
      is_marker=true,
      last_active=None,
      first_prompt="Child",
      events=events.replace_all(old="original", new="original-sr-1"),
    ),
  ])
}

///|
async test "JSON import prepares independent ordinary sessions and their children" {
  let source : @protocol.SessionImportSource = JsonFile(text=dataset())
  let records = @session_import.prepare(source)
  assert_eq(records.length(), 2)
  assert_eq(records[0].title, "Imported test")
  assert_true(
    records[0].session.id() != @session_import.prepare(source)[0].session.id(),
  )
  assert_eq(records[0].session.system_prompt(), "old workspace")
  assert_eq(records[0].session.last_sequence(), 1)
  assert_eq(
    records[1].session.id().value(),
    records[0].session.id().value() + "-sr-1",
  )
}

///|
async test "invalid JSON and incomplete logs are rejected before writing" {
  for
    text in [
      "not json",
      "{}",
      "[]",
      dataset(events="{\"version\":2,\"id\":\"x\",\"system_prompt\":\"\"}\n"),
      dataset(
        events="{\"version\":1,\"id\":\"x\",\"system_prompt\":\"\"}\n{partial",
      ),
      dataset().replace_all(
        old="original-sr-1",
        new="original-sr-1/../../elsewhere",
      ),
    ] {
    let refused = try {
      ignore(@session_import.prepare(JsonFile(text~)))
      false
    } catch {
      _ => true
    }
    assert_true(refused)
  }
}

///|
test "OpenSeek share links resolve only to the public JSON resource" {
  for suffix in ["", "/", "/preview", "/files/json", "?utm_source=test#preview"] {
    assert_eq(
      @session_import.share_json_url(
        "https://shares.example/v1/shares/sh_test" + suffix,
      ),
      "https://shares.example/v1/shares/sh_test/files/json",
    )
  }
  for
    url in [
      "file:///tmp/test", "https://user:password@example/v1/shares/sh_x", "https://example/v1/shares/../config",
      "https://example/v1/shares/sh_x/files/html", "https://example/other", "https://example/v1/shares/sh_x%2F..",
    ] {
    let refused = try {
      ignore(@session_import.share_json_url(url))
      false
    } catch {
      @session_import.SessionImportError(_) => true
      error => raise error
    }
    assert_true(refused)
  }
}

///|
async test "share download is anonymous and expiry leaves no imported record" {
  let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_task_group(group => {
    let receiver = group.spawn(() => {
      for code in [200, 410, 302] {
        let connection = server.accept()
        defer connection.close()
        let request = connection.read_request()
        assert_eq(request.path, "/v1/shares/sh_test/files/json")
        assert_true(request.headers.get("Authorization") is None)
        assert_true(request.headers.get("Cookie") is None)
        connection.send_response(code, "Test")
        connection.text.write(
          if code == 200 {
            dataset()
          } else {
            "unavailable"
          },
        )
        connection.end_response()
      }
    })
    let source : @protocol.SessionImportSource = ShareLink(
      url="http://127.0.0.1:\{server.local_addr().port}/v1/shares/sh_test",
    )
    let records = @session_import.prepare(source)
    assert_eq(records[0].title, "Imported test")
    for expected in ["expired", "HTTP 302"] {
      let message = try {
        ignore(@session_import.prepare(source))
        ""
      } catch {
        @session_import.SessionImportError(message) => message
        error => raise error
      }
      assert_true(message.contains(expected))
    }
    receiver.wait()
  })
}

///|
fn dataset_with_artifacts(
  parent_artifacts~ : Map[String, String] = Map([]),
  child_artifacts~ : Map[String, String] = Map([]),
) -> String {
  let session = @agent_session.Session(
    SessionId("original"),
    system_prompt="old workspace",
  ).append(User(UserMessage(Content([Text("Hello from imported history")]))))
  let header : @log.SessionFileHeader = {
    id: "original",
    system_prompt: "old workspace",
  }
  let text = StringBuilder()
  text.write_string(ToJson::to_json(header).stringify() + "\n")
  for event in session.events() {
    text.write_string(ToJson::to_json(event).stringify() + "\n")
  }
  let events = text.to_string()
  @viz_export.StandaloneExport("", "").json([
    @viz_export.Session(
      key="session-0",
      id="original",
      root="cloud://original",
      root_label="Cloud",
      is_marker=true,
      last_active=None,
      first_prompt="Imported with artifacts",
      events~,
      artifacts=parent_artifacts,
    ),
    @viz_export.Session(
      key="session-1",
      id="original-sr-1",
      root="cloud://original",
      root_label="Cloud",
      is_marker=true,
      last_active=None,
      first_prompt="Child",
      events=events.replace_all(old="original", new="original-sr-1"),
      artifacts=child_artifacts,
    ),
  ])
}

///|
async test "JSON import decodes session-scoped artifacts, skips workspace previews, and rejects unsafe or conflicting entries" {
  let find_artifact = (
    items : Array[@session_import.ImportedArtifact],
    target : @workspace_file_ref.ArtifactLocation,
  ) => {
    for item in items {
      if item.location == target {
        return Some(item.content)
      }
    }
    None
  }
  let valid = dataset_with_artifacts(
    parent_artifacts=Map([
      ("artifact/dashboard-v1.html", "<main>dash</main>"),
      ("./artifact/dashboard-v1.html", "<main>dash</main>"),
      ("artifact/sub/workspace-only.html", "<p>workspace nested</p>"),
      ("scratch/artifact/demo.html", "<h1>demo</h1>"),
      ("./scratch/artifact/demo.html", "<h1>demo</h1>"),
      ("scratch\\artifact\\sub\\chart.svg", "<svg/>"),
      ("reports/summary.html", "<h1>workspace preview only</h1>"),
    ]),
    child_artifacts=Map([("scratch/artifact/child.html", "<div>child</div>")]),
  )
  let records = @session_import.prepare(JsonFile(text=valid))
  assert_eq(records.length(), 2)
  assert_eq(records[0].artifacts.length(), 3)
  assert_eq(
    find_artifact(records[0].artifacts, SessionArtifact("dashboard-v1.html")),
    Some("<main>dash</main>"),
  )
  assert_eq(
    find_artifact(records[0].artifacts, LegacyScratchArtifact("demo.html")),
    Some("<h1>demo</h1>"),
  )
  assert_eq(
    find_artifact(records[0].artifacts, LegacyScratchArtifact("sub/chart.svg")),
    Some("<svg/>"),
  )
  assert_eq(records[1].artifacts.length(), 1)
  assert_eq(
    find_artifact(records[1].artifacts, LegacyScratchArtifact("child.html")),
    Some("<div>child</div>"),
  )

  // Reject unsafe paths, unknown artifact owners, NUL content, and collisions.
  let bad_payloads : Array[String] = [
    dataset_with_artifacts(
      parent_artifacts=Map([
        ("artifact/Dash.html", "one"),
        ("artifact/dash.html", "one"),
      ]),
    ),
    dataset_with_artifacts(
      parent_artifacts=Map([
        ("artifact/dash.html", "one"),
        ("./artifact/dash.html", "two"),
      ]),
    ),
    dataset_with_artifacts(
      parent_artifacts=Map([("artifact/NUL.html", "device")]),
    ),
    dataset_with_artifacts(
      parent_artifacts=Map([("artifact/a?b.html", "illegal")]),
    ),
    dataset_with_artifacts(
      parent_artifacts=Map([("scratch/artifact/../escape.html", "bad")]),
    ),
    dataset_with_artifacts(parent_artifacts=Map([("/etc/passwd", "bad")])),
    dataset_with_artifacts(
      parent_artifacts=Map([("file:///tmp/a.html", "bad")]),
    ),
    dataset_with_artifacts(
      parent_artifacts=Map([("scratch/artifact/.git/config", "bad")]),
    ),
    dataset_with_artifacts(
      parent_artifacts=Map([("scratch/artifact/nul.html", "a\u{0}b")]),
    ),
    dataset_with_artifacts(
      parent_artifacts=Map([
        ("scratch/artifact/demo.html", "one"),
        ("./scratch/artifact/demo.html", "two"),
      ]),
    ),
    dataset_with_artifacts(
      parent_artifacts=Map([
        ("scratch/artifact/Demo.html", "one"),
        ("scratch/artifact/demo.html", "one"),
      ]),
    ),
    dataset_with_artifacts(
      parent_artifacts=Map([
        ("scratch/artifact/sub", "file"),
        ("scratch/artifact/sub/page.html", "nested"),
      ]),
    ),
    dataset_with_artifacts(
      parent_artifacts=Map([("scratch/artifact/demo.html:hidden", "ads")]),
    ),
    dataset_with_artifacts(
      parent_artifacts=Map([("scratch/artifact/NUL.html", "device")]),
    ),
    dataset_with_artifacts(
      parent_artifacts=Map([("scratch/artifact/NUL .html", "device-space")]),
    ),
    dataset_with_artifacts(
      parent_artifacts=Map([("scratch/artifact/CON .html", "device-space")]),
    ),
    dataset_with_artifacts(
      parent_artifacts=Map([("scratch/artifact/CONIN$.html", "device")]),
    ),
    dataset_with_artifacts(
      parent_artifacts=Map([("scratch/artifact/CONOUT$.svg", "device")]),
    ),
    dataset_with_artifacts(
      parent_artifacts=Map([("scratch/artifact/COM¹.html", "device")]),
    ),
    dataset_with_artifacts(
      parent_artifacts=Map([("scratch/artifact/LPT³.html", "device")]),
    ),
    dataset_with_artifacts(
      parent_artifacts=Map([("scratch/artifact/con", "device")]),
    ),
    dataset_with_artifacts(
      parent_artifacts=Map([("scratch/artifact/COM1.svg", "device")]),
    ),
    dataset_with_artifacts(
      parent_artifacts=Map([("scratch/artifact/lpt9.html", "device")]),
    ),
    dataset_with_artifacts(
      parent_artifacts=Map([("scratch/artifact/a?b.html", "illegal")]),
    ),
    dataset_with_artifacts(
      parent_artifacts=Map([("scratch/artifact/a|b.html", "illegal")]),
    ),
    dataset_with_artifacts(
      parent_artifacts=Map([("scratch/artifact/a\u{1}b.html", "ctrl")]),
    ),
    dataset_with_artifacts(
      parent_artifacts=Map([("scratch/artifact/demo.html.", "trailing-dot")]),
    ),
    dataset_with_artifacts(
      parent_artifacts=Map([("artifact/ a.html", "leading-space")]),
    ),
    dataset_with_artifacts(
      parent_artifacts=Map([("artifact/bad\u{7f}.html", "del-char")]),
    ),
    dataset_with_artifacts(
      parent_artifacts=Map([("scratch/artifact/.chart.html", "hidden-legacy")]),
    ),
    dataset_with_artifacts(
      parent_artifacts=Map([("scratch/artifact/demo.html ", "trailing-space")]),
    ),
  ]
  for text in bad_payloads {
    let refused = try {
      ignore(@session_import.prepare(JsonFile(text~)))
      false
    } catch {
      @session_import.SessionImportError(_) => true
      error => raise error
    }
    assert_true(refused)
  }
  // Unknown `/api/artifacts/<owner>` entry is rejected.
  guard @json.parse(valid) is Object(obj) else { fail("expected object") }
  obj["/api/artifacts/foreign-session"] = Json::string(
    Json::object({ "scratch/artifact/a.html": Json::string("x") }).stringify(),
  )
  let unknown_owner_refused = try {
    ignore(
      @session_import.prepare(JsonFile(text=Json::object(obj).stringify())),
    )
    false
  } catch {
    @session_import.SessionImportError(_) => true
    error => raise error
  }
  assert_true(unknown_owner_refused)
  // Flat `artifact/target` is accepted (nested dir blacklist applies only to legacy trees).
  let flat_target = dataset_with_artifacts(
    parent_artifacts=Map([("artifact/target", "ok")]),
  )
  let target_records = @session_import.prepare(JsonFile(text=flat_target))
  assert_eq(
    find_artifact(target_records[0].artifacts, SessionArtifact("target")),
    Some("ok"),
  )
}
