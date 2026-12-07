///|
async fn operation_result(
  tool : @agent_tool.AgentToolDefinition,
  args : Json,
) -> @agent_tool.ToolOutput {
  let action = @agent_tool.execute_tool_call(
    @agent_tool.AgentToolCall::from_arguments(tool.name, args),
    Tools([tool]),
  )
  guard action is Respond(out) else { fail("expected response") }
  out
}

///|
async test "file tools retain scope restrictions in direct and programmatic calls" {
  @vfs.with_tmpdir(ws => {
    @vfs.FileSystem({ "allowed/a": "old", "outside": "old" }).write_to(ws)
    let scope = @write_scope.WriteScope::create(root=ws, allowed_paths=[
      "allowed",
    ])
    let state = @agent_tool.FileStateMap()
    let tools = @agent_tool.Tools([
      state.serialize(@edit.definition(workspace_root=ws, write_scope=scope)),
      state.serialize(
        @multi_edit.definition(workspace_root=ws, write_scope=scope),
      ),
      state.serialize(@write.definition(workspace_root=ws, write_scope=scope)),
    ])
    let outside : Json = {
      "file": "outside",
      "old_string": "old",
      "new_string": "new",
      "start_line": 1,
    }
    let calls : Array[(String, Json)] = [
      (
        "edit",
        {
          "path": "outside",
          "old_string": "old",
          "new_string": "new",
          "start_line": 1,
        },
      ),
      (
        "multi_edit",
        {
          "edits": [
            {
              "file": "allowed/a",
              "old_string": "old",
              "new_string": "new",
              "start_line": 1,
            },
            outside,
          ],
        },
      ),
      ("write", { "path": "outside", "content": "new" }),
    ]
    for registry in [tools, tools.program_tools()] {
      for (name, args) in calls {
        guard registry.find(name) is Some(tool) else { fail("missing tool") }
        assert_false(tool.can_request_approval())
        let out = operation_result(tool, args)
        assert_true(out.is_error)
        assert_true(out.content.contains("write blocked"))
        assert_eq(@fs.read_text("\{ws}/allowed/a"), "old")
        assert_eq(@fs.read_text("\{ws}/outside"), "old")
      }
    }
  })
}

///|
async test "write refuses to replace existing source" {
  @vfs.with_tmpdir(ws => {
    let path = "\{ws}/template.mbt"
    let before = "///|\nfn template() -> Int { 1 }\n"
    let after = "///|\nfn template() -> Int { 2 }\n"
    let tool = @write.definition()
    let created = operation_result(tool, { "path": path, "content": before })
    assert_false(created.is_error, msg=created.content)
    let scope = @write_scope.WriteScope::create(root=ws, allowed_paths=[
      "allowed",
    ])
    let scoped = @write.definition(write_scope=scope)
    for writer in [tool, scoped] {
      let overwrite = operation_result(writer, {
        "path": path,
        "content": after,
      })
      assert_true(overwrite.is_error)
      assert_eq(@fs.read_text(path), before)
    }
  })
}
