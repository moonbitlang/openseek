///|
/// Only a controller-driven turn can receive steering while this tool waits.
fn wait_for_answer(
  runtime : @agent_runtime.AgentRuntime,
  received : (String) -> Bool,
) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="wait_for_answer",
    description="After ask_user, continue independent work first. If further work requires the answer, pass the returned id here. This keeps the current turn open until user input arrives or the turn is stopped. Read the incoming message before proceeding.",
    schema=JsonSchema({
      "type": "object",
      "properties": { "request_id": { "type": "string", "minLength": 1 } },
      "required": ["request_id"],
      "additionalProperties": false,
    }),
    execute=Async(args => {
      guard args is { "request_id": String(id), .. } && !id.is_blank() else {
        return @agent_tool.respond(
          "wait_for_answer requires a request_id",
          is_error=true,
        )
      }
      if !received(id) {
        runtime.wait_for_user_input()
      }
      @agent_tool.respond("User input is available; read the conversation.")
    }),
  )
}

///|
async test "wait_for_answer accepts an earlier receipt and wakes on new steering" {
  let runtime = @agent_runtime.AgentRuntime()
  let tool = wait_for_answer(runtime, id => id == "already-answered")
  @async.with_timeout(1500, () => {
    ignore(run_async_tool(tool, { "request_id": "already-answered" }))
    @async.with_task_group(group => {
      let mut returned = false
      let waiting = group.spawn(() => {
        ignore(run_async_tool(tool, { "request_id": "pending" }))
        returned = true
      })
      @async.pause()
      assert_false(returned)
      runtime.queue_steer(
        Prompt(
          Content([Text("my answer")]),
          submission_id=Some("pending-result"),
        ),
      )
      waiting.wait()
      assert_eq(runtime.drain_steers().length(), 1)
    })
  })
}
