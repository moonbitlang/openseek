///|
async test "live and archived listings read stores without an engine executable" {
  let dir = @fs.tmpdir(prefix="openseek-direct-list-")
  defer @fs.remove(dir, recursive=true)
  let workspaces = @workspaces.Registry(home=Path(dir))
  let manager = @engine.new_engine_actor("unused", workspaces~).manager()
  let workspace = dir + "/project"
  let broken = dir + "/broken"
  let empty = dir + "/empty"
  @fs.mkdir(dir + "/.openseek", recursive=true)
  @fs.write_text(
    dir + "/.openseek/workspaces.json",
    ({ "workspaces": [workspace, broken, empty] } : Json).stringify(),
    create_mode=CreateOrTruncate,
  )
  let store = @store.SessionStore(workspace + "/.openseek")
  let original = @agent_session.Session(SessionId("renamed"), system_prompt="")
  store.create(original.append(User(UserMessage(Content([Text("original")])))))
  assert_true(store.set_title(SessionId("renamed"), "Explicit title"))
  store.create(
    @agent_session.Session(SessionId("prompt"), system_prompt="").append(
      User(UserMessage(Content([Text("  first line\nsecond line  ")]))),
    ),
  )
  store.create(
    @agent_session.Session(SessionId("shell"), system_prompt="").append(
      User(
        UserMessage(
          Content([
            Text(
              @command_context.encode(
                "git status\ngit log",
                Ok({
                  exit_code: Some(0),
                  text: "",
                  output_limit_reached: false,
                }),
              ),
            ),
          ]),
        ),
      ),
    ),
  )
  @fs.mkdir(workspace + "/.openseek/sessions/husk", recursive=true)
  @fs.write_text(
    workspace + "/.openseek/sessions/.DS_Store",
    "finder metadata",
    create_mode=CreateOrTruncate,
  )
  // Only POSIX permits a backslash within a directory name.
  if !(@async.platform is Windows) {
    @fs.mkdir(workspace + "/.openseek/sessions/bad\\name", recursive=true)
  }
  let archive = @store.SessionStore(workspace + "/.openseek/archived")
  archive.create(Session(SessionId("archived"), system_prompt=""))
  assert_true(archive.set_title(SessionId("archived"), "Archived title"))
  @fs.write_text(
    workspace + "/.openseek/archived/sessions/.DS_Store",
    "finder metadata",
    create_mode=CreateOrTruncate,
  )
  let corrupt = @store.SessionStore(broken + "/.openseek")
  corrupt.create(Session(SessionId("bad"), system_prompt=""))
  @fs.write_text(
    broken + "/.openseek/sessions/bad/session-title",
    " ",
    create_mode=CreateOrTruncate,
  )
  let reply = @engine.list_sessions(manager)
  assert_eq(reply.groups.length(), 3)
  let group = reply.groups[0]
  assert_eq(group.error, "")
  assert_eq(group.sessions.length(), 4)
  let titles = Map::from_array(group.sessions.map(row => (row.id, row.title)))
  assert_eq(titles.get("renamed"), Some(Some("Explicit title")))
  assert_eq(titles.get("prompt"), Some(Some("first line")))
  assert_eq(titles.get("shell"), Some(Some("$ git status")))
  assert_eq(titles.get("husk"), Some(Some("")))
  assert_eq(group.sessions[3].id, "husk")
  assert_eq(group.sessions[3].updated_at_ms, None)
  for row in group.sessions[:3] {
    let modified = @fs.mtime(store.session_file(SessionId(row.id)))
    assert_eq(row.updated_at_ms, Some(modified.msec().to_double()))
  }
  assert_true(reply.groups[1].error.contains("session title must not be blank"))
  assert_eq(reply.groups[1].sessions.length(), 0)
  assert_eq(reply.groups[2].error, "")
  assert_eq(reply.groups[2].sessions.length(), 0)
  let archived = @engine.archived_sessions(manager)
  assert_eq(archived.groups[0].error, "")
  assert_eq(archived.groups[0].sessions.length(), 1)
  assert_eq(archived.groups[0].sessions[0].title, Some("Archived title"))
  let title_hits = @engine.search_sessions(manager, {
    query: "  EXPLICIT  ",
    include_archived: false,
    generation: None,
    limit: None,
    include_titles: None,
  })
  assert_eq(title_hits.hits.length(), 1)
  assert_eq(title_hits.hits[0].session, "renamed")
  assert_true(title_hits.hits[0].title_matched)
  assert_eq(title_hits.hits[0].excerpt, None)
  assert_eq(title_hits.errors.length(), 1)
  assert_false(title_hits.has_more)
  // Without a MoonxProvider, search_sessions runs title-only.
  let body_only = @engine.search_sessions(manager, {
    query: "original",
    include_archived: false,
    generation: None,
    limit: None,
    include_titles: None,
  })
  assert_eq(body_only.hits.length(), 0)
  let id_only = @engine.search_sessions(manager, {
    query: "renamed",
    include_archived: false,
    generation: None,
    limit: None,
    include_titles: None,
  })
  assert_eq(id_only.hits.length(), 0)
  let live_only = @engine.search_sessions(manager, {
    query: "Archived title",
    include_archived: false,
    generation: None,
    limit: None,
    include_titles: None,
  })
  assert_eq(live_only.hits.length(), 0)
  let with_archived = @engine.search_sessions(manager, {
    query: "Archived title",
    include_archived: true,
    generation: None,
    limit: None,
    include_titles: None,
  })
  assert_eq(with_archived.hits.length(), 1)
  assert_true(with_archived.hits[0].archived)
  let blank = @engine.search_sessions(manager, {
    query: "  ",
    include_archived: true,
    generation: None,
    limit: None,
    include_titles: None,
  })
  assert_eq(blank.hits.length(), 0)
  assert_eq(blank.errors.length(), 0)
  // Other writers, including CLI sessions and archive moves, must remain
  // visible after Desktop has already listed the same session.
  assert_true(store.set_title(SessionId("renamed"), "Updated title"))
  assert_eq(
    @engine.search_sessions(manager, {
      query: "explicit",
      include_archived: false,
      generation: None,
      limit: None,
      include_titles: None,
    }).hits.length(),
    0,
  )
  assert_eq(
    @engine.search_sessions(manager, {
      query: "updated title",
      include_archived: false,
      generation: None,
      limit: None,
      include_titles: None,
    }).hits.length(),
    1,
  )
  store.create(
    @agent_session.Session(SessionId("prompt"), system_prompt="").append(
      User(UserMessage(Content([Text("Rewritten prompt")]))),
    ),
  )
  assert_eq(
    @engine.search_sessions(manager, {
      query: "rewritten",
      include_archived: false,
      generation: None,
      limit: None,
      include_titles: None,
    }).hits.length(),
    0,
  )
  assert_eq(
    @engine.search_sessions(manager, {
      query: "first line",
      include_archived: false,
      generation: None,
      limit: None,
      include_titles: None,
    }).hits.length(),
    1,
  )
  @fs.rename(
    workspace + "/.openseek/sessions/prompt",
    workspace + "/.openseek/archived/sessions/prompt",
  )
  assert_eq(
    @engine.search_sessions(manager, {
      query: "first line",
      include_archived: false,
      generation: None,
      limit: None,
      include_titles: None,
    }).hits.length(),
    0,
  )
  let moved = @engine.search_sessions(manager, {
    query: "first line",
    include_archived: true,
    generation: None,
    limit: None,
    include_titles: None,
  })
  assert_eq(moved.hits.length(), 1)
  assert_true(moved.hits[0].archived)
  // Reusing a live path after an archive move initializes a new title.
  let recreated = @agent_session.Session(SessionId("prompt"), system_prompt="")
  store.create(recreated.append(User(UserMessage(Content([Text("Before")])))))
  assert_eq(
    @engine.search_sessions(manager, {
      query: "before",
      include_archived: false,
      generation: None,
      limit: None,
      include_titles: None,
    }).hits.length(),
    1,
  )
  // A same-ID transcript replacement preserves the saved title.
  store.create(recreated.append(User(UserMessage(Content([Text("After!")])))))
  assert_eq(
    @engine.search_sessions(manager, {
      query: "before",
      include_archived: false,
      generation: None,
      limit: None,
      include_titles: None,
    }).hits.length(),
    1,
  )
  assert_eq(
    @engine.search_sessions(manager, {
      query: "after!",
      include_archived: false,
      generation: None,
      limit: None,
      include_titles: None,
    }).hits.length(),
    0,
  )
  @fs.remove(store.session_file(SessionId("prompt")))
  let husks = @engine.list_sessions(manager).groups[0].sessions
  guard husks.iter().find_first(row => row.id == "prompt") is Some(husk) else {
    fail("expected the session directory to remain visible")
  }
  assert_eq(husk.updated_at_ms, None)
  assert_eq(husk.title, Some("Before"))
  @fs.remove(workspace + "/.openseek/sessions/prompt", recursive=true)
  store.create(recreated.append(User(UserMessage(Content([Text("")])))))
  let titles = Map::from_array(
    @engine.list_sessions(manager).groups[0].sessions.map(row => {
      (row.id, row.title)
    }),
  )
  assert_eq(titles.get("prompt"), Some(Some("")))
  store.create(
    recreated.append(User(UserMessage(Content([Text("Recovered")])))),
  )
  assert_eq(
    @engine.search_sessions(manager, {
      query: "recovered",
      include_archived: false,
      generation: None,
      limit: None,
      include_titles: None,
    }).hits.length(),
    1,
  )
  @fs.remove(workspace + "/.openseek/sessions/prompt", recursive=true)
  assert_eq(
    @engine.search_sessions(manager, {
      query: "recovered",
      include_archived: false,
      generation: None,
      limit: None,
      include_titles: None,
    }).hits.length(),
    0,
  )
  store.create(
    recreated.append(User(UserMessage(Content([Text("New session")])))),
  )
  assert_eq(
    @engine.search_sessions(manager, {
      query: "new session",
      include_archived: false,
      generation: None,
      limit: None,
      include_titles: None,
    }).hits.length(),
    1,
  )
  verify_engine_body_search()
}

///|
async fn verify_engine_body_search() -> Unit {
  let dir = @fs.tmpdir(prefix="openseek-engine-body-search-")
  defer @fs.remove(dir, recursive=true)
  let workspaces = @workspaces.Registry(home=Path(dir))
  let manager = @engine.new_engine_actor("unused", workspaces~).manager()
  let workspace = dir + "/project"
  let retired_root = dir + "/retired_chats"
  let retired_chat = retired_root + "/managed"
  @fs.mkdir(dir + "/.openseek", recursive=true)
  @fs.mkdir(retired_root, recursive=true)
  let canonical_retired_root = @pathx.Path(@fs.realpath(retired_root))
    .resolve()
    .resource_path()
  @fs.write_text(
    dir + "/.openseek/workspaces.json",
    ({ "workspaces": [workspace, retired_chat] } : Json).stringify(),
    create_mode=CreateOrTruncate,
  )
  let store = @store.SessionStore(workspace + "/.openseek")
  // Acceptance example: title doesn't match, assistant message does.
  let release = @agent_session.Session(SessionId("release"), system_prompt="")
    .append(User(UserMessage(Content([Text("Prep checklist")]))))
    .append(Assistant(AssistantMessage("Use the ceramic gasket.")))
  store.create(release)
  assert_true(store.set_title(SessionId("release"), "Release notes"))
  // Both title and body match -> must appear once with title_matched=true + excerpt.
  let both = @agent_session.Session(SessionId("both"), system_prompt="").append(
    User(UserMessage(Content([Text("Buy ceramic gasket spares")]))),
  )
  store.create(both)
  assert_true(store.set_title(SessionId("both"), "Ceramic gasket order"))
  // Archived body match -> excluded when include_archived=false, included when true.
  let archive = @store.SessionStore(workspace + "/.openseek/archived")
  archive.create(
    @agent_session.Session(SessionId("old"), system_prompt="").append(
      Assistant(AssistantMessage("Old ceramic gasket note")),
    ),
  )
  assert_true(archive.set_title(SessionId("old"), "Old hardware"))
  // Retired chat workspace -> excluded by exclude_chat_root.
  let retired = @store.SessionStore(retired_chat + "/.openseek")
  retired.create(
    @agent_session.Session(SessionId("retired"), system_prompt="").append(
      Assistant(AssistantMessage("Retired ceramic gasket")),
    ),
  )
  // Title-only session: matches title, not message body.
  let title_only = @agent_session.Session(
    SessionId("title-only"),
    system_prompt="",
  ).append(User(UserMessage(Content([Text("Nothing relevant here")]))))
  store.create(title_only)
  assert_true(
    store.set_title(SessionId("title-only"), "Ceramic gasket title only"),
  )
  let moonx = @moonbit.MoonxProvider(
    engine="unused",
    runtime_dir=None,
    source=External,
  )
  let reply = @engine.search_sessions(
    manager,
    {
      query: "ceramic gasket",
      include_archived: false,
      generation: Some(4),
      limit: Some(10),
      include_titles: None,
    },
    moonx~,
    exclude_chat_root=canonical_retired_root,
  )
  assert_eq(reply.generation, 4)
  assert_false(reply.cancelled)
  assert_eq(reply.body_error, None)
  assert_eq(reply.hits.length(), 3)
  let by_id = Map::from_array(reply.hits.map(hit => (hit.session, hit)))
  guard by_id.get("release") is Some(release_hit) else {
    fail("expected release body hit")
  }
  assert_eq(release_hit.title, "Release notes")
  assert_false(release_hit.title_matched)
  guard release_hit.excerpt is Some(excerpt) else { fail("expected excerpt") }
  assert_eq(excerpt.role, Assistant)
  assert_eq(excerpt.text, "Use the ceramic gasket.")
  guard by_id.get("both") is Some(both_hit) else {
    fail("expected deduplicated both hit")
  }
  assert_true(both_hit.title_matched)
  assert_true(both_hit.excerpt is Some(_))
  guard by_id.get("title-only") is Some(title_only_hit) else {
    fail("expected title-only hit when include_titles is omitted")
  }
  assert_true(title_only_hit.title_matched)
  assert_eq(title_only_hit.excerpt, None)
  // Body-only mode skips full directory listing and reads title/mtime lazily
  // only for matched sessions (so an unrelated corrupt session-title is untouched).
  store.create(
    @agent_session.Session(SessionId("corrupt-title"), system_prompt="").append(
      User(UserMessage(Content([Text("Unrelated text")]))),
    ),
  )
  @fs.write_text(
    workspace + "/.openseek/sessions/corrupt-title/session-title",
    " ",
    create_mode=CreateOrTruncate,
  )
  let body_only_reply = @engine.search_sessions(
    manager,
    {
      query: "ceramic gasket",
      include_archived: false,
      generation: Some(7),
      limit: Some(10),
      include_titles: Some(false),
    },
    moonx~,
    exclude_chat_root=canonical_retired_root,
  )
  assert_eq(body_only_reply.generation, 7)
  assert_eq(body_only_reply.errors.length(), 0)
  assert_eq(body_only_reply.body_error, None)
  assert_eq(body_only_reply.hits.length(), 2)
  assert_false(body_only_reply.hits.any(hit => hit.session == "title-only"))
  let body_by_id = Map::from_array(
    body_only_reply.hits.map(hit => (hit.session, hit)),
  )
  guard body_by_id.get("release") is Some(lazy_release) else {
    fail("expected lazy release hit")
  }
  assert_eq(lazy_release.title, "Release notes")
  assert_true(lazy_release.updated_at_ms is Some(_))
  assert_false(lazy_release.title_matched)
  guard body_by_id.get("both") is Some(lazy_both) else {
    fail("expected lazy both hit")
  }
  assert_eq(lazy_both.title, "Ceramic gasket order")
  assert_true(lazy_both.updated_at_ms is Some(_))
  @fs.remove(workspace + "/.openseek/sessions/corrupt-title", recursive=true)
  // With include_archived=true, archived body match is included too.
  let with_archived = @engine.search_sessions(
    manager,
    {
      query: "ceramic gasket",
      include_archived: true,
      generation: Some(5),
      limit: Some(10),
      include_titles: None,
    },
    moonx~,
    exclude_chat_root=canonical_retired_root,
  )
  assert_eq(with_archived.hits.length(), 4)
  assert_true(
    with_archived.hits.any(hit => hit.session == "old" && hit.archived),
  )
  // Unavailable toolchain reports body_error while preserving title hits.
  let broken_moonx = @moonbit.MoonxProvider(
    engine="/nonexistent/engine",
    runtime_dir=Some(Path(dir + "/missing-runtime")),
    source=Bundled(
      platform="missing",
      seed_dir=@pathx.Path(dir + "/missing-seed").resolve(),
    ),
  )
  let degraded = @engine.search_sessions(
    manager,
    {
      query: "ceramic gasket",
      include_archived: false,
      generation: Some(6),
      limit: Some(10),
      include_titles: None,
    },
    moonx=broken_moonx,
    exclude_chat_root=canonical_retired_root,
  )
  assert_true(degraded.body_error is Some(_))
  assert_eq(degraded.hits.length(), 2)
  assert_true(degraded.hits.all(hit => hit.title_matched))
}
