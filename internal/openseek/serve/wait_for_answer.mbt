///|
/// Only a controller-driven turn can receive steering while this tool waits.
fn wait_for_answer(
  runtime : @agent_runtime.AgentRuntime,
  session : () -> @agent_session.Session,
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
    // Observes input without consuming it or holding the file-operation gate.
    concurrent_safe=true,
    execute=Async(args => {
      guard args is { "request_id": String(id), .. } && !id.is_blank() else {
        return @agent_tool.respond(
          "wait_for_answer requires a request_id",
          is_error=true,
        )
      }
      let received = session()
        .events()
        .iter()
        .any(event => {
          event.item() is User(user) &&
          user.submission_id() == Some(id + "-result")
        })
      if !received {
        runtime.wait_for_user_input()
      }
      @agent_tool.respond("User input is available; read the conversation.")
    }),
  )
}
