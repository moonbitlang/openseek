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
            // language = mbtx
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

///|
async test "build_tools registers artifact gatekeeper and blocks direct writes to artifacts_dir" {
  @vfs.with_tmpdir(root => {
    let workspace = "\{root}/project"
    let scratch = "\{root}/session/scratch"
    let artifacts = "\{root}/session/artifacts"
    @fs.mkdir(workspace)
    @async.with_task_group(group => {
      let without_artifacts = @agent.build_tools(
        AgentRuntime(workspace_root=workspace),
        AgentTaskScope(group),
      )
      assert_true(without_artifacts.find("artifact") is None)
      let tools = @agent.build_tools(
        AgentRuntime(workspace_root=workspace),
        AgentTaskScope(group),
        session_scratch_dir=scratch,
        session_artifacts_dir=artifacts,
      )
      assert_true(tools.find("artifact") is Some(_))
      // General write is blocked from targeting artifacts_dir even before it exists.
      let blocked_write = @agent_tool.execute_tool_call(
        @agent_tool.AgentToolCall::from_arguments("write", {
          "path": "\{artifacts}/sneak.html",
          "content": "<h1>nope</h1>",
        }),
        tools,
      )
      guard blocked_write is Respond(out) else {
        fail("expected write response")
      }
      assert_true(out.is_error)
      assert_true(out.content.contains("artifact tool"))
      assert_false(@fs.exists(artifacts))
      // Publishing through the artifact tool succeeds cleanly.
      let published = @agent_tool.execute_tool_call(
        @agent_tool.AgentToolCall::from_arguments("artifact", {
          "action": "publish",
          "name": "ok-v1.html",
          "content": "<h1>ok</h1>",
        }),
        tools,
      )
      guard published is Respond(pub_out) else {
        fail("expected artifact response")
      }
      assert_false(pub_out.is_error, msg=pub_out.content)
      assert_eq(@fs.read_text("\{artifacts}/ok-v1.html"), "<h1>ok</h1>")
      // edit and multi_edit are also blocked on published artifacts.
      let blocked_edit = @agent_tool.execute_tool_call(
        @agent_tool.AgentToolCall::from_arguments("edit", {
          "path": "\{artifacts}/ok-v1.html",
          "old_string": "ok",
          "new_string": "tampered",
          "start_line": 1,
        }),
        tools,
      )
      guard blocked_edit is Respond(edit_out) else {
        fail("expected edit response")
      }
      assert_true(edit_out.is_error)
      assert_true(edit_out.content.contains("artifact tool"))
      let blocked_multi = @agent_tool.execute_tool_call(
        @agent_tool.AgentToolCall::from_arguments("multi_edit", {
          "edits": [
            {
              "file": "\{artifacts}/ok-v1.html",
              "old_string": "ok",
              "new_string": "tampered",
              "start_line": 1,
            },
          ],
        }),
        tools,
      )
      guard blocked_multi is Respond(multi_out) else {
        fail("expected multi_edit response")
      }
      assert_true(multi_out.is_error)
      assert_true(multi_out.content.contains("artifact tool"))
      assert_eq(@fs.read_text("\{artifacts}/ok-v1.html"), "<h1>ok</h1>")
    })
  })
}
