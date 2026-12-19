///|
#cfg(not(platform="windows"))
async test "ConversationExport::capture embeds interactive HTML referenced only in finish terminal answers" {
  let dir = @fs.tmpdir(prefix="openseek-export-finish-only-")
  defer @fs.remove(dir, recursive=true)
  let workspaces = @workspaces.Registry(home=Path("\{dir}/global"))
  let workspace = attach_run_workspace(workspaces, Path(dir))
  let store = @store.SessionStore("\{dir}/ws/.openseek")
  let id : @agent_session.SessionId = SessionId("finish-only")
  let answer = "Here is the interactive view:\n\n```openseek-file artifact\nscratch/artifact/finish-only.html\n```"
  store.create(
    @agent_session.Session(id, system_prompt="system")
    .append(User(UserMessage(Content([Text("build a chart")]))))
    .append(Terminal(Finished(answer))),
  )
  let artifact_dir = store.artifact_dir(id)
  @fsx.ensure_dir(Path(artifact_dir))
  let html = "<!doctype html><button>Interactive finish artifact</button>"
  @fs.write_text("\{artifact_dir}/finish-only.html", html)
  let manager = new_engine_manager("unused", workspaces~)
  manager.pump = Serving(sessions=Map([]))
  let live_export = ConversationExport::capture(
    manager,
    {
      session: "finish-only",
      workspace,
      title: "Finish only",
      archived: false,
    },
    "<script src=\"/viz_app.js\"></script>",
    "",
  )
  assert_true(live_export.json.contains("/api/artifacts/finish-only"))
  assert_true(live_export.json.contains("scratch/artifact/finish-only.html"))
  assert_true(live_export.json.contains("Interactive finish artifact"))
  assert_true(
    archive_session_commit(manager, "finish-only", (_, _) => ()) is None,
  )
  let archived_export = ConversationExport::capture(
    manager,
    { session: "finish-only", workspace, title: "Finish only", archived: true, },
    "<script src=\"/viz_app.js\"></script>",
    "",
  )
  assert_true(archived_export.json.contains("/api/artifacts/finish-only"))
  assert_true(
    archived_export.json.contains("scratch/artifact/finish-only.html"),
  )
  assert_true(archived_export.json.contains("Interactive finish artifact"))
}

///|
fn find_legacy_artifact(
  artifacts : Array[@session_import.ImportedArtifact],
  rel : String,
) -> String? {
  for item in artifacts {
    if item.location == LegacyScratchArtifact(rel) {
      return Some(item.content)
    }
  }
  None
}

///|
#cfg(not(platform="windows"))
async test "ConversationExport::capture caps artifacts and filters non-portable entries so local re-import always succeeds" {
  with_worktree_fork_fixture((manager, repo, store, _checkout) => {
    let workspace = repo.resource_path()
    let root = @workspaces.store_root(repo)
    let artifact_root = root
      .join("sessions")
      .join("s-src")
      .join("scratch")
      .join("artifact")
    @fsx.ensure_dir(artifact_root.to_path())
    let body = StringBuilder()
    // Skipped dir, depth-9, and Windows-unsafe device name must be omitted by export.
    @fsx.ensure_dir(artifact_root.join("target").to_path())
    @fs.write_text(
      artifact_root.join("target").join("skip.html").to_string(),
      "<p>skip</p>",
      create_mode=CreateOrTruncate,
    )
    body.write_string(
      "```openseek-file artifact\nscratch/artifact/target/skip.html\n```\n",
    )
    let deep_dir = artifact_root
      .join("d1")
      .join("d2")
      .join("d3")
      .join("d4")
      .join("d5")
      .join("d6")
      .join("d7")
      .join("d8")
      .join("d9")
    @fsx.ensure_dir(deep_dir.to_path())
    @fs.write_text(
      deep_dir.join("deep.html").to_string(),
      "<p>deep</p>",
      create_mode=CreateOrTruncate,
    )
    body.write_string(
      "```openseek-file artifact\nscratch/artifact/d1/d2/d3/d4/d5/d6/d7/d8/d9/deep.html\n```\n",
    )
    @fs.write_text(
      artifact_root.join("NUL .html").to_string(),
      "<p>device</p>",
      create_mode=CreateOrTruncate,
    )
    body.write_string(
      "```openseek-file artifact\nscratch/artifact/NUL .html\n```\n",
    )
    // 66 valid artifacts -> export keeps the first 64 so re-import stays within cap.
    for i in 0..<66 {
      let name = "w-\{i}.html"
      @fs.write_text(
        artifact_root.join(name).to_string(),
        "<p>widget \{i}</p>",
        create_mode=CreateOrTruncate,
      )
      body.write_string(
        "```openseek-file artifact\nscratch/artifact/\{name}\n```\n",
      )
    }
    let saved = store.load(SessionId("s-src"))
    ignore(store.append(saved, Assistant(AssistantMessage(body.to_string()))))
    let exported = ConversationExport::capture(
      manager,
      { session: "s-src", workspace, title: "Capped export", archived: false, },
      "<script src=\"/viz_app.js\"></script>",
      "",
    )
    let prepared = @session_import.prepare(JsonFile(text=exported.json))
    assert_eq(prepared[0].artifacts.length(), @session_import.MaxArtifactFiles)
    assert_true(
      find_legacy_artifact(prepared[0].artifacts, "w-0.html") is Some(_),
    )
    assert_true(
      find_legacy_artifact(prepared[0].artifacts, "w-63.html") is Some(_),
    )
    assert_true(
      find_legacy_artifact(prepared[0].artifacts, "w-64.html") is None,
    )
    assert_true(
      find_legacy_artifact(prepared[0].artifacts, "target/skip.html") is None,
    )
    assert_true(
      find_legacy_artifact(prepared[0].artifacts, "NUL .html") is None,
    )
    let imported_id = import_session(
      manager,
      { source: JsonFile(text=exported.json), workspace, worktree_of: None, },
      on_created=_ => (),
      on_worktree_changed=(_, _) => (),
    )
    assert_true(store.exists(SessionId(imported_id)))
  })
}

///|
#cfg(not(platform="windows"))
async test "ConversationExport::capture budgets huge titles and share multipart limits accurately" {
  with_worktree_fork_fixture((manager, repo, store, _checkout) => {
    let workspace = repo.resource_path()
    let root = @workspaces.store_root(repo)
    let artifact_root = root
      .join("sessions")
      .join("s-src")
      .join("scratch")
      .join("artifact")
    @fsx.ensure_dir(artifact_root.to_path())
    // Three 5 MiB plain HTML artifacts alongside a 2 MiB unrenamed title:
    // total without budgeting would exceed 16 MiB and fail local re-import.
    let payload_5m = "a".repeat(5 * 1024 * 1024)
    for name in ["p1.html", "p2.html", "p3.html"] {
      @fs.write_text(
        artifact_root.join(name).to_string(),
        payload_5m,
        create_mode=CreateOrTruncate,
      )
    }
    let body = [
      "```openseek-file artifact\nscratch/artifact/p1.html\n```", "```openseek-file artifact\nscratch/artifact/p2.html\n```",
      "```openseek-file artifact\nscratch/artifact/p3.html\n```",
    ].join("\n")
    let saved = store.load(SessionId("s-src"))
    ignore(store.append(saved, Assistant(AssistantMessage(body))))
    let huge_title = "T".repeat(2 * 1024 * 1024)
    let exported = ConversationExport::capture(
      manager,
      { session: "s-src", workspace, title: huge_title, archived: false, },
      "<script src=\"/viz_app.js\"></script>",
      "",
    )
    assert_true(
      @utf8.encode(exported.json).length() <= @session_import.MaxImportBytes,
    )
    let prepared = @session_import.prepare(JsonFile(text=exported.json))
    assert_eq(prepared[0].artifacts.length(), 2)
    assert_true(
      find_legacy_artifact(prepared[0].artifacts, "p1.html") is Some(_),
    )
    assert_true(
      find_legacy_artifact(prepared[0].artifacts, "p2.html") is Some(_),
    )
    assert_true(find_legacy_artifact(prepared[0].artifacts, "p3.html") is None)

    // Multipart upload cap (e.g. share/feedback) must specifically account for
    // `<` -> `\u003c` escaping expansion in HTML: each 1.5 MB quote-free SVG has
    // 400k `<` chars (+2 MB in HTML -> 5 MB combined vs 3 MB unexpanded). With a
    // 2 MB bundle and 10.5 MB cap, the second file passes max_read (1.75 MB >=
    // 1.5 MB) and would fit without `<` expansion (8 MB <= 10.5 MB), so only the
    // `<` -> `\u003c` budget rejects it.
    let share_id : @agent_session.SessionId = SessionId("s-share")
    let lt_row = "<g><p>x</p></g>"
    let dense_svg = lt_row.repeat(100_000)
    store.create(
      @agent_session.Session(share_id, system_prompt="system")
      .append(User(UserMessage(Content([Text("draw")]))))
      .append(
        Assistant(
          AssistantMessage(
            "```openseek-file artifact\nscratch/artifact/dense-1.svg\n```\n```openseek-file artifact\nscratch/artifact/dense-2.svg\n```",
          ),
        ),
      ),
    )
    let share_artifact_root = root
      .join("sessions")
      .join("s-share")
      .join("scratch")
      .join("artifact")
    @fsx.ensure_dir(share_artifact_root.to_path())
    @fs.write_text(
      share_artifact_root.join("dense-1.svg").to_string(),
      dense_svg,
      create_mode=CreateOrTruncate,
    )
    @fs.write_text(
      share_artifact_root.join("dense-2.svg").to_string(),
      dense_svg,
      create_mode=CreateOrTruncate,
    )
    let mp_cap = 10_500_000
    let share_export = ConversationExport::capture(
      manager,
      {
        session: "s-share",
        workspace,
        title: "Share cap test",
        archived: false,
      },
      "<html><script src=\"/viz_app.js\"></script></html>",
      "b".repeat(2_000_000),
      max_multipart_bytes=mp_cap,
    )
    let combined = @utf8.encode(share_export.html).length() +
      @utf8.encode(share_export.json).length()
    assert_true(combined <= mp_cap)
    let share_prepared = @session_import.prepare(
      JsonFile(text=share_export.json),
    )
    assert_eq(share_prepared[0].artifacts.length(), 1)
    assert_true(
      find_legacy_artifact(share_prepared[0].artifacts, "dense-1.svg")
      is Some(_),
    )
    assert_true(
      find_legacy_artifact(share_prepared[0].artifacts, "dense-2.svg") is None,
    )

    // Small non-UTF-8 / binary artifacts must charge only their actual read
    // bytes so they never exhaust the 32 MiB read budget and drop valid HTML.
    let bin_id : @agent_session.SessionId = SessionId("s-bin")
    let bin_md = StringBuilder()
    let bin_root = root
      .join("sessions")
      .join("s-bin")
      .join("scratch")
      .join("artifact")
    @fsx.ensure_dir(bin_root.to_path())
    for i in 0..<8 {
      let name = "bad-\{i}.html"
      @fs.write_binary(
        bin_root.join(name).to_string(),
        b"\xff\xfe\x00not-utf8",
        create_mode=CreateOrTruncate,
      )
      bin_md.write_string(
        "```openseek-file artifact\nscratch/artifact/\{name}\n```\n",
      )
    }
    @fs.write_text(
      bin_root.join("good.html").to_string(),
      "<h1>still exported</h1>",
      create_mode=CreateOrTruncate,
    )
    bin_md.write_string(
      "```openseek-file artifact\nscratch/artifact/good.html\n```\n",
    )
    store.create(
      @agent_session.Session(bin_id, system_prompt="system")
      .append(User(UserMessage(Content([Text("mixed")]))))
      .append(Assistant(AssistantMessage(bin_md.to_string()))),
    )
    let bin_export = ConversationExport::capture(
      manager,
      { session: "s-bin", workspace, title: "Mixed", archived: false, },
      "<script src=\"/viz_app.js\"></script>",
      "",
    )
    let bin_prepared = @session_import.prepare(JsonFile(text=bin_export.json))
    assert_eq(bin_prepared[0].artifacts.length(), 1)
    assert_eq(
      find_legacy_artifact(bin_prepared[0].artifacts, "good.html"),
      Some("<h1>still exported</h1>"),
    )
  })
}

///|
test "double_json_escaped_cost matches Json::stringify for controls, quotes, `<`, and multi-byte UTF-8" {
  let samples = [
    "", "plain ascii", "\"quotes\" and \\backslashes\\", "<div class=\"a\">&lt;</div>",
    "\n\r\t\u{08}\u{0c}", "\u{01}\u{07}\u{0b}\u{1b}\u{1f}", "é 中 🚀 <tag>",
  ]
  for sample in samples {
    let (json_cost, html_extra) = double_json_escaped_cost(sample)
    let actual_double = Json::string(Json::string(sample).stringify()).stringify()
    let expected_json = @utf8.encode(actual_double).length().to_int64() - 2L
    let expected_html_extra = count_lt(actual_double) * 5L
    assert_true(json_cost >= expected_json)
    assert_eq(json_cost, expected_json)
    assert_eq(html_extra, expected_html_extra)
  }
}

///|
#cfg(not(platform="windows"))
async test "ConversationExport::capture embeds canonical artifact/<name> files from sessions/<id>/artifacts" {
  let dir = @fs.tmpdir(prefix="openseek-export-canonical-artifact-")
  defer @fs.remove(dir, recursive=true)
  let workspaces = @workspaces.Registry(home=Path("\{dir}/global"))
  let workspace = attach_run_workspace(workspaces, Path(dir))
  let store = @store.SessionStore("\{dir}/ws/.openseek")
  let id : @agent_session.SessionId = SessionId("canonical-art")
  let answer = "View:\n\n```openseek-file artifact\nartifact/dashboard-v1.html\n```"
  store.create(
    @agent_session.Session(id, system_prompt="system")
    .append(User(UserMessage(Content([Text("build dashboard")]))))
    .append(Terminal(Finished(answer))),
  )
  let artifacts_dir = store.artifacts_dir(id)
  @fsx.ensure_dir(Path(artifacts_dir))
  @fs.write_text(
    "\{artifacts_dir}/dashboard-v1.html",
    "<!doctype html><main>Canonical durable artifact</main>",
  )
  let manager = new_engine_manager("unused", workspaces~)
  manager.pump = Serving(sessions=Map([]))
  let live_export = ConversationExport::capture(
    manager,
    {
      session: "canonical-art",
      workspace,
      title: "Canonical",
      archived: false,
    },
    "<script src=\"/viz_app.js\"></script>",
    "",
  )
  assert_true(live_export.json.contains("/api/artifacts/canonical-art"))
  assert_true(live_export.json.contains("artifact/dashboard-v1.html"))
  assert_true(live_export.json.contains("Canonical durable artifact"))
}

///|
#cfg(not(platform="windows"))
async test "ConversationExport::capture blocks intra-session symlink escapes and skips invalid session artifact names" {
  let dir = @fs.tmpdir(prefix="openseek-export-security-")
  defer @fs.remove(dir, recursive=true)
  let workspaces = @workspaces.Registry(home=Path("\{dir}/global"))
  let workspace = attach_run_workspace(workspaces, Path(dir))
  let store = @store.SessionStore("\{dir}/ws/.openseek")
  let id : @agent_session.SessionId = SessionId("sec-art")
  let long_name = "中".repeat(43) + ".html"
  let answer =
    $|```openseek-file artifact
    $|report.html
    $|```
    $|```openseek-file artifact
    $|artifact/good.html
    $|```
    $|```openseek-file artifact
    $|artifact/leak.html
    $|```
    $|```openseek-file artifact
    $|artifact/NUL.html
    $|```
    $|```openseek-file artifact
    $|artifact/\{long_name}
    $|```
    $|```openseek-file artifact
    $|scratch/artifact/.chart.html
    $|```
    $|```openseek-file artifact
    $|artifact/target.html
    $|```
  store.create(
    @agent_session.Session(id, system_prompt="system")
    .append(User(UserMessage(Content([Text("check")]))))
    .append(Terminal(Finished(answer))),
  )
  let artifacts_dir = store.artifacts_dir(id)
  let scratch_dir = store.scratch_dir(id)
  @fsx.ensure_dir(Path(artifacts_dir))
  @fsx.ensure_dir(Path("\{scratch_dir}/artifact"))
  @fs.write_text("\{artifacts_dir}/good.html", "<p>good</p>")
  @fs.write_text("\{artifacts_dir}/target.html", "<p>target</p>")
  @fs.write_text("\{scratch_dir}/secret.txt", "SECRET_SCRATCH_TOKEN")
  @fs.write_text("\{scratch_dir}/artifact/.chart.html", "HIDDEN_LEGACY_TOKEN")
  // Intra-session symlink from artifacts/ into sibling scratch/ must be blocked.
  @fs.symlink(target="../scratch/secret.txt", "\{artifacts_dir}/leak.html")
  // Workspace files with invalid session artifact names must NEVER be exported via workspace fallback.
  @fsx.ensure_dir(Path("\{dir}/ws/artifact"))
  @fs.write_text("\{dir}/ws/report.html", "PRIVATE_WORKSPACE_REPORT")
  @fs.write_text("\{dir}/ws/artifact/NUL.html", "POISON_NUL")
  @fs.write_text("\{dir}/ws/artifact/\{long_name}", "POISON_LONG")
  let manager = new_engine_manager("unused", workspaces~)
  manager.pump = Serving(sessions=Map([]))
  let exported = ConversationExport::capture(
    manager,
    { session: "sec-art", workspace, title: "Security", archived: false, },
    "<script src=\"/viz_app.js\"></script>",
    "",
  )
  assert_true(exported.json.contains("artifact/good.html"))
  assert_true(exported.json.contains("artifact/target.html"))
  assert_false(exported.json.contains("SECRET_SCRATCH_TOKEN"))
  assert_false(exported.json.contains("HIDDEN_LEGACY_TOKEN"))
  assert_false(exported.json.contains("PRIVATE_WORKSPACE_REPORT"))
  assert_false(exported.json.contains("POISON_NUL"))
  assert_false(exported.json.contains("POISON_LONG"))
  // The resulting export must cleanly pass session_import validation.
  let prepared = @session_import.prepare(JsonFile(text=exported.json))
  assert_eq(prepared[0].artifacts.length(), 2)
}

///|
#cfg(not(platform="windows"))
async test "ConversationExport::capture blocks symlinked artifacts, scratch, and scratch/artifact directories" {
  let dir = @fs.tmpdir(prefix="openseek-export-dirlink-")
  defer @fs.remove(dir, recursive=true)
  let outside = "\{dir}/outside-private"
  @fsx.ensure_dir(Path(outside))
  @fs.write_text("\{outside}/secret.html", "OUTSIDE_SECRET_HTML")
  @fsx.ensure_dir(Path("\{outside}/artifact"))
  @fs.write_text("\{outside}/artifact/legacy.html", "OUTSIDE_LEGACY_HTML")
  let workspaces = @workspaces.Registry(home=Path("\{dir}/global"))
  let workspace = attach_run_workspace(workspaces, Path(dir))
  let store = @store.SessionStore("\{dir}/ws/.openseek")
  let manager = new_engine_manager("unused", workspaces~)
  manager.pump = Serving(sessions=Map([]))

  // Case 1: sessions/<id>/artifacts -> /outside-private AND sessions/<id>/scratch -> /outside-private
  let id1 : @agent_session.SessionId = SessionId("dirlink-1")
  let answer1 =
    $|```openseek-file artifact
    $|artifact/secret.html
    $|```
    $|```openseek-file artifact
    $|scratch/artifact/legacy.html
    $|```
  store.create(
    @agent_session.Session(id1, system_prompt="system")
    .append(User(UserMessage(Content([Text("check")]))))
    .append(Terminal(Finished(answer1))),
  )
  let s1_dir = "\{dir}/ws/.openseek/sessions/dirlink-1"
  @fs.symlink(target=outside, "\{s1_dir}/artifacts")
  @fs.symlink(target=outside, "\{s1_dir}/scratch")
  let exported1 = ConversationExport::capture(
    manager,
    { session: "dirlink-1", workspace, title: "DirLink1", archived: false, },
    "<script src=\"/viz_app.js\"></script>",
    "",
  )
  assert_false(exported1.json.contains("OUTSIDE_SECRET_HTML"))
  assert_false(exported1.json.contains("OUTSIDE_LEGACY_HTML"))

  // Case 2: sessions/<id>/scratch/artifact -> /outside-private AND leaf symlink inside artifacts/
  let id2 : @agent_session.SessionId = SessionId("dirlink-2")
  let answer2 =
    $|```openseek-file artifact
    $|artifact/alias.html
    $|```
    $|```openseek-file artifact
    $|scratch/artifact/secret.html
    $|```
  store.create(
    @agent_session.Session(id2, system_prompt="system")
    .append(User(UserMessage(Content([Text("check")]))))
    .append(Terminal(Finished(answer2))),
  )
  let s2_dir = "\{dir}/ws/.openseek/sessions/dirlink-2"
  @fsx.ensure_dir(Path("\{s2_dir}/artifacts"))
  @fs.write_text("\{s2_dir}/artifacts/real.html", "REAL_ONLY")
  @fs.symlink(target="real.html", "\{s2_dir}/artifacts/alias.html")
  @fsx.ensure_dir(Path("\{s2_dir}/scratch"))
  @fs.symlink(target=outside, "\{s2_dir}/scratch/artifact")
  let exported2 = ConversationExport::capture(
    manager,
    { session: "dirlink-2", workspace, title: "DirLink2", archived: false, },
    "<script src=\"/viz_app.js\"></script>",
    "",
  )
  assert_false(exported2.json.contains("REAL_ONLY"))
  assert_false(exported2.json.contains("OUTSIDE_SECRET_HTML"))
}
