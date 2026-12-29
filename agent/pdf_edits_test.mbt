///|
async test "a fresh session discovers pending PDF edits once without submitting their text" {
  let root = @fs.tmpdir(prefix="pdf-notice-")
  defer @fs.remove(root, recursive=true)
  let dir = @pdf_edits.directory(root, create=true).unwrap()
  let name = @pdf_edits.filename("docs/deck.pdf")
  let header : @pdf_edits.Header = {
    pdf: "docs/deck.pdf",
    sha256: "a".repeat(64),
    count: 1,
  }
  let data = ToJson::to_json(header).stringify() +
    "\n{\"updated\":\"private text\"}\n"
  @fs.write_text("\{dir}/\{name}", data)
  for id in ["first", "second"] {
    @async.with_task_group() <| group => {
      let bodies = []
      guard goal_test_server(group, bodies, probe_calls=1) is Some(url) else {
        return
      }
      let _ = @agent.run_turn_in_scope(
        runtime=AgentRuntime(workspace_root=root),
        scope=AgentTaskScope(group),
        client=Client(
          api_key="test",
          model=Deepseek(V4Flash),
          api_url=url,
          thinking=Max,
        ),
        session=Session(SessionId(id), system_prompt="system"),
        content=Content([Text("Rebuild the deck")]),
        append_item=(session, item) => session.append(item),
        max_steps=3,
        tools=goal_probe_tools(),
      )
      assert_eq(bodies.length(), 2)
      for body in bodies {
        assert_eq(body.split(@pdf_edits.Directory).count(), 2, msg=body)
        assert_false(body.contains(name))
        assert_false(body.contains(header.pdf))
        assert_false(body.contains(header.sha256))
        assert_false(body.contains("private text"))
      }
    }
  }
  assert_eq(@fs.read_text("\{dir}/\{name}"), data)
}
