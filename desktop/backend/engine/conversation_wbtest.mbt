///|
async test "standalone drafts, recovery, and history work without registered projects" {
  let home = @pathx.Path(@fs.realpath(@fs.tmpdir(prefix="conversation-"))).resolve()
  defer @fs.remove(home.to_string(), recursive=true)
  let workspaces = @workspaces.Registry(home=home.to_path())
  let manager = new_engine_manager("unused", workspaces~)
  manager.pump = Serving(sessions=Map([]))
  let query : @protocol.ConversationWorkspacePayload = {
    session: "first",
    recreate: false,
  }
  let draft = conversation_workspace(manager, query)
  let workspace = draft.workspace
  assert_false(draft.missing)
  assert_eq(draft.directory, None)
  let root = home.join(".openseek/conversation")
  let cwd = root.join("workspaces/first")
  let attachment : @protocol.PrepareAttachmentPayload = {
    workspace,
    session: "first",
    source: AttachmentBytes(name="notes.txt", data_base64="YWJj"),
  }
  assert_true(
    @files.prepare_attachment(attachment, workspaces~)
    is AttachmentUploadRequired(..),
  )
  assert_false(@fs.exists(root.to_string()))
  guard @files.import_attachment(attachment, workspaces~)
    is ImportedAttachment(path=imported_path) else {
    fail("expected standalone attachment import to succeed")
  }
  ignore(
    @files.stage_attachments(
      {
        session: "first",
        workspace,
        source_root: workspace,
        paths: [imported_path],
      },
      workspaces~,
    ),
  )
  assert_eq(@fs.read_text(cwd.join(Relative(imported_path)).to_string()), "abc")
  assert_true(list_sessions(manager).groups.is_empty())
  let store = @store.SessionStore(root.to_string())
  store.create(
    @agent_session.Session(SessionId("first"), system_prompt="").append(
      User(UserMessage(Content([Text("hello")]))),
    ),
  )
  assert_eq(@work_dir.session_cwd("first", workspaces~), Some(cwd))
  assert_eq(
    @work_dir.resolve_in_workspace("first", ".", workspace~, workspaces~),
    Some(cwd),
  )
  assert_eq(
    @work_dir.resolve_in_workspace(
      "other",
      ".",
      workspace=cwd.resource_path(),
      workspaces~,
    ),
    None,
  )
  assert_eq(
    @work_dir.resolve_in_workspace("first", "../other", workspace~, workspaces~),
    None,
  )
  rename_session(manager, { session: "first", workspace, title: "My title", })
  guard list_sessions(manager).groups is [group] else {
    fail("missing conversation group")
  }
  assert_eq(group.workspace, workspace)
  assert_eq(group.sessions[0].title, Some("My title"))
  assert_true(workspaces.registered().is_empty())
  let restarted = new_engine_manager("unused", workspaces~)
  restarted.pump = Serving(sessions=Map([]))
  assert_eq(
    conversation_workspace(restarted, query).directory,
    Some(cwd.resource_path()),
  )
  @fs.remove(cwd.to_string(), recursive=true)
  assert_true(conversation_workspace(restarted, query).missing)
  let loaded = load_session(restarted, {
    session: "first",
    workspace: Some(workspace),
  })
  assert_eq(loaded.session.id, Some("first"))
  assert_true(
    @files.import_attachment(attachment, workspaces~)
    is ImportAttachmentRefused(_),
  )
  assert_false(@fs.exists(cwd.to_string()))
  let recovered = conversation_workspace(restarted, { ..query, recreate: true, })
  assert_eq(recovered.directory, Some(cwd.resource_path()))
  assert_false(recovered.missing)
  assert_true(@fs.readdir(cwd.to_string()).is_empty())
  let archived = archive_session(restarted, "first", (_, _) => ())
  assert_true(archived is Archived({ groups: [_], }))
  assert_true(list_sessions(restarted).groups.is_empty())
  let hits = search_sessions(restarted, {
    query: "My title",
    include_archived: true,
    limit: None,
    generation: None,
    include_titles: None,
  })
  assert_true(hits.hits is [{ archived: true, .. }])
  assert_eq(hits.hits[0].workspace, workspace)
  let exported = ConversationExport::capture(
    restarted,
    { session: "first", workspace, title: "My title", archived: true, },
    "<script src=\"/viz_app.js\"></script>",
    "",
  )
  let imported = import_session(
    restarted,
    { source: JsonFile(text=exported.json), workspace, worktree_of: None, },
    on_created=_ => (),
    on_worktree_changed=(_, _) => (),
  )
  assert_true(store.exists(SessionId(imported)))
  assert_eq(
    conversation_workspace(restarted, { session: imported, recreate: false, }).directory,
    None,
  )
  assert_true(@fs.exists(cwd.to_string()))
  ignore(unarchive_session(restarted, "first", (_, _) => ()))
  assert_eq(@work_dir.session_cwd("first", workspaces~), Some(cwd))
  assert_true(
    delete_session(restarted, "first", workspace, (_, _) => ()) is Deleted,
  )
  assert_false(@fs.exists(cwd.to_string()))
  assert_true(workspaces.registered().is_empty())
}

///|
#cfg(not(platform="windows"))
async test "a standalone fork shares files across restart and archive until its last holder is deleted" {
  let home = @pathx.Path(@fs.realpath(@fs.tmpdir(prefix="conversation-fork-"))).resolve()
  defer @fs.remove(home.to_string(), recursive=true)
  let workspaces = @workspaces.Registry(home=home.to_path())
  let executable = home.join("engine.sh").to_string()
  @fs.write_text(executable, worktree_fork_engine_script())
  assert_eq(@process.run("chmod", ["+x", executable]).exit_code, 0)
  let manager = new_engine_manager(executable, workspaces~)
  manager.pump = Serving(sessions=Map([]))
  guard @session_store.conversation_scope(workspaces) is Some(scope) else {
    fail("missing home")
  }
  let workspace = scope.workspace.resource_path()
  let store = @store.SessionStore(scope.root.to_string())
  for original in ["first", "second"] {
    let cwd = scope.ensure_conversation(original)
    let file = cwd.join("game.txt").to_string()
    @fs.write_text(file, "game")
    store.create(
      @agent_session.Session(SessionId(original), system_prompt="").append(
        User(UserMessage(Content([Text("make a game")]))),
      ),
    )
    let request : @protocol.SessionForkPayload = {
      session: original,
      workspace,
      through: 1,
      source_title: "Game",
      model: "deepseek-flash",
      side_chat: None,
    }
    async fn fork(payload : @protocol.SessionForkPayload) -> String {
      fork_session(manager, payload, on_created=_ => (), on_worktree_changed=(
        _,
        _,
      ) => ()).session
    }
    let side = fork({ ..request, side_chat: Some(true), })
    assert_eq(scope.conversation_directory(side), Ready(cwd))
    assert_eq(scope.conversation_directory(side + "-sr-1"), Ready(cwd))
    let copy = fork(request)
    let restarted = new_engine_manager("unused", workspaces~)
    restarted.pump = Serving(sessions=Map([]))
    let info = conversation_workspace(restarted, {
      session: copy,
      recreate: false,
    })
    assert_true(info.shared)
    assert_eq(info.directory, Some(cwd.resource_path()))
    let (first, last) = if original == "first" {
      (original, copy)
    } else {
      (copy, original)
    }
    ignore(archive_session(restarted, last, (_, _) => ()))
    assert_true(
      delete_session(restarted, first, workspace, (_, _) => ()) is Deleted,
    )
    assert_eq(@fs.read_text(file), "game")
    if first == original {
      try scope.ensure_conversation(original) catch {
        _ => ()
      } noraise {
        _ => fail("reused a surviving fork's directory")
      }
    }
    assert_false(
      conversation_workspace(restarted, { session: last, recreate: false, }).shared,
    )
    ignore(delete_archived_session(restarted, last, workspace, (_, _) => ()))
    assert_false(@fs.exists(cwd.to_string()))
  }
}

///|
async test "editing the first message transfers standalone files to the replacement" {
  let home = @pathx.Path(@fs.realpath(@fs.tmpdir(prefix="conversation-edit-"))).resolve()
  defer @fs.remove(home.to_string(), recursive=true)
  let workspaces = @workspaces.Registry(home=home.to_path())
  let manager = new_engine_manager("unused", workspaces~)
  manager.pump = Serving(sessions=Map([]))
  guard @session_store.conversation_scope(workspaces) is Some(scope) else {
    fail("missing home")
  }
  let workspace = scope.workspace.resource_path()
  let store = @store.SessionStore(scope.root.to_string())
  let cwd = scope.ensure_conversation("original")
  let file = cwd.join("game.txt").to_string()
  @fs.write_text(file, "saved")
  store.create(
    @agent_session.Session(SessionId("original"), system_prompt="test")
    .append(User(UserMessage(Content([Text("original")]))))
    .append(Terminal(Finished("answer"))),
  )
  let reply = edit_session(
    manager,
    {
      session: "original",
      workspace,
      through: None,
      model: "deepseek-flash",
      source_title: "Original",
      source_sequence: 2,
      task: "edited",
      images: [],
      attachment_paths: [],
      thinking: None,
      reasoning_effort: None,
      approval: None,
      max_steps: None,
    },
    start=start => {
      assert_eq(start.workspace, workspace)
      assert_eq(scope.ensure_conversation(start.session), cwd)
      ignore(
        store.append(
          Session(SessionId(start.session), system_prompt="test"),
          User(
            UserMessage(
              Content([Text(start.task)]),
              submission_id?=start.submission_id,
            ),
          ),
        ),
      )
    },
    on_created=_ => (),
    on_deleted=(_, _) => (),
    on_worktree_changed=(_, _) => (),
  )
  assert_false(store.exists(SessionId("original")))
  assert_eq(scope.conversation_directory(reply.session), Ready(cwd))
  assert_eq(@fs.read_text(file), "saved")
  assert_true(
    delete_session(manager, reply.session, workspace, (_, _) => ()) is Deleted,
  )
  assert_false(@fs.exists(cwd.to_string()))
}
