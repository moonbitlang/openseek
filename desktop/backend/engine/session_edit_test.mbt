///|
async test "single edit waits for the submitted message before deleting its source" {
  let dir = @fs.realpath(@fs.tmpdir(prefix="openseek-single-edit-"))
  defer @fs.remove(dir, recursive=true)
  let root = @pathx.Path(dir)
  let workspaces = @workspaces.Registry(home=root.join("global"))
  let workspace = attach_test_workspace(
    workspaces,
    root.join("ws").resolve(),
    git=false,
  ).resource_path()
  let selected = @session_store.ArchivedStore::for_workspace(
    workspace,
    workspaces~,
  )
  let store = @store.SessionStore(selected.root.to_string())
  let source = @agent_session.Session(SessionId("source"), system_prompt="test")
    .append(User(UserMessage(Content([Text("original")]))))
    .append(Terminal(Finished("answer")))
  store.create(source)
  let custom_prompt = "  Custom instructions\n中文\n"
  @openseek/atomic_file.write_text_atomic(
    @pathx.Path(store.session_file(SessionId("source")))
    .dirname()
    .join("system-prompt.md")
    .to_string(),
    custom_prompt,
  )
  with_running_engine(workspaces, manager => {
    let payload : @protocol.SessionEditPayload = {
      session: "source",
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
    }
    let created : Array[String] = []
    let removed : Array[String] = []
    // A failed submission surfaces its original error and leaves both identities.
    try
      @engine.edit_session(
        manager,
        payload,
        start=_ => raise @engine.EngineError("start failed"),
        on_created=id => created.push(id),
        on_deleted=(id, _) => removed.push(id),
        on_worktree_changed=(_, _) => (),
      )
    catch {
      @engine.EngineError(message) => assert_eq(message, "start failed")
      error => raise error
    } noraise {
      _ => fail("accepted a failed start")
    }
    assert_true(store.exists(SessionId("source")))
    assert_eq(created.length(), 1)
    assert_true(removed.is_empty())
    @async.with_task_group(group => {
      let reply = @engine.edit_session(
        manager,
        payload,
        start=start => {
          assert_eq(start.task, "edited")
          assert_eq(start.system_prompt, Some(custom_prompt))
          ignore(
            group.spawn(() => {
              @async.sleep(40)
              assert_true(store.exists(SessionId("source")))
              assert_true(removed.is_empty())
              ignore(
                store.append(
                  Session(
                    SessionId(start.session),
                    system_prompt=start.system_prompt.unwrap(),
                  ),
                  User(
                    UserMessage(
                      Content([Text(start.task)]),
                      submission_id?=start.submission_id,
                    ),
                  ),
                ),
              )
            }),
          )
        },
        on_created=id => created.push(id),
        on_deleted=(id, _) => removed.push(id),
        on_worktree_changed=(_, _) => (),
      )
      assert_eq(created.length(), 2)
      assert_eq(removed, ["source"])
      assert_false(store.exists(SessionId("source")))
      assert_eq(
        store.load(SessionId(reply.session)).system_prompt(),
        custom_prompt,
      )
    })
  })
}
