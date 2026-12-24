///|
/// Tool definition for `ask_user`: ask the user structured questions in the
/// active conversation without blocking the turn.
///
/// ## Arguments
/// - `questions` (array, required, minItems 1): non-empty list of
///   `{ id, title, options? }` objects with unique non-blank `id`s, non-blank
///   `title`s, and optional non-blank suggested `options`.
///
/// ## Result
/// - `Respond` with `{"id": ..., "status": "pending", "answers": null}` (in
///   both `content` and structured `data`), plus a one-line `brief` summarizing
///   the question(s).
/// - Malformed arguments produce `Respond(is_error=true)` so the model can
///   recover without aborting the turn.
///
/// Conditionally registered only when the host enables interactive session
/// questions. Kept off `control` (cannot run at the hard context ceiling) and
/// off `program_callable` (direct conversational tool, not a PTC script leaf).
pub fn definition(
  ask~ : async (@protocol.AskUserPayload) -> String,
) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="ask_user",
    description=@protocol.AskUserDescription,
    schema=JsonSchema(@protocol.ask_user_schema()),
    execute=Async(arguments => execute(arguments, ask)),
  )
}

///|
async fn execute(
  arguments : Json,
  ask : async (@protocol.AskUserPayload) -> String,
) -> @agent_tool.ToolAction {
  let payload : @protocol.AskUserPayload = @json.from_json(arguments) catch {
    error =>
      return @agent_tool.respond(
        "error: invalid ask_user arguments: \{error}",
        is_error=true,
      )
  }
  let id = ask(payload)
  let receipt = @protocol.question_receipt(id)
  @agent_tool.respond(
    receipt.stringify(),
    brief=format_brief(payload),
    data=receipt,
  )
}

///|
fn format_brief(payload : @protocol.AskUserPayload) -> String {
  match payload.questions {
    [first] => @agent_tool.brief_line("ask_user \{first.title}")
    [first, ..] =>
      @agent_tool.brief_line(
        "ask_user \{payload.questions.length()} questions · \{first.title}",
      )
    [] => "ask_user"
  }
}
