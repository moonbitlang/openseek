///|
/// A turn built by `run_turn_with_append` offers `escalated` only when the
/// caller hands it a channel — which is the plumbing best-of-N runs were
/// missing. The since-removed `openseek run --concurrency N --approval always` parsed the flag,
/// discarded it, and built every attempt's runtime without one, so the
/// argument was never advertised and the option was silently inert.
///
/// The registry is what proves it: the field's presence in `mbtx`'s
/// schema is decided by the runtime's channel, so asserting on the schema
/// asserts the whole chain from this parameter down.
async test "a turn advertises escalation exactly when it is given a channel" {
  @async.with_task_group(group => {
    let confined = @agent.build_tools(AgentRuntime(), AgentTaskScope(group))
    guard confined.find("mbtx") is Some(tool) else { fail("mbtx tool missing") }
    let JsonSchema(schema) = tool.schema
    guard schema is { "properties": Object(properties), .. } else {
      fail("expected an object schema")
    }
    assert_false(properties.contains("escalated"))
    let asking = @agent.build_tools(
      AgentRuntime(approval=ApprovalChannel(_ => Rejected)),
      AgentTaskScope(group),
    )
    guard asking.find("mbtx") is Some(tool) else { fail("mbtx tool missing") }
    let JsonSchema(schema) = tool.schema
    guard schema is { "properties": Object(properties), .. } else {
      fail("expected an object schema")
    }
    assert_true(properties.contains("escalated"))
  })
}

///|
async test "registered mbtx receives the session scratch write permission" {
  @vfs.with_tmpdir(root => {
    let workspace = "\{root}/project"
    let scratch = "\{root}/session/scratch"
    @fs.mkdir(workspace)
    @async.with_task_group(group => {
      let tools = @agent.build_tools(
        AgentRuntime(workspace_root=workspace),
        AgentTaskScope(group),
        session_scratch_dir=scratch,
      )
      let result = @agent_tool.execute_tool_call(
        @agent_tool.AgentToolCall::from_arguments("mbtx", {
          "description": "Write a session scratch file",
          "source": (
            #|---
            #|import { "moonbitlang/async", "moonbitlang/async/fs", "moonbitlang/core/env" }
            #|---
            #|fn main { @fs.write_file(@env.args()[1], "retained") }
          ),
          "filename": "\{scratch}/helper.mbtx",
          "args": ["\{scratch}/value.txt"],
          "ptc": false,
        }),
        tools,
      )
      guard result is Respond(out) else { fail("expected mbtx response") }
      assert_false(out.is_error, msg=out.content)
    })
    // Agent task cleanup removes its temporary jobs, not session scratch.
    assert_eq(@fs.read_text("\{scratch}/value.txt"), "retained")
    assert_true(@fs.exists("\{scratch}/helper.mbtx"))
  })
}
