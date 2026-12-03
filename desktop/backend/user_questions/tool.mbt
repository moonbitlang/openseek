///|
pub fn Service::tool(
  questions : Service,
  validate : async (String) -> Unit,
  changed : () -> Unit,
) -> @mcp.Tool {
  {
    name: "ask_user",
    description: @wire.AskUserDescription,
    input_schema: @wire.ask_user_schema(),
    call: call => {
      let payload : @protocol.AskUserPayload = @json.from_json(call.arguments)
      validate(call.session)
      let id = questions.request(call.session, payload)
      changed()
      [Text(@wire.question_receipt(id).stringify())]
    },
  }
}
