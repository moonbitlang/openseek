///|
pub fn Service::tool(
  questions : Service,
  owner : (String) -> String? raise,
  changed : () -> Unit,
) -> @mcp.Tool {
  {
    name: "ask_user",
    description: @wire.AskUserDescription,
    input_schema: @wire.ask_user_schema(),
    call: call => {
      let payload : @protocol.AskUserPayload = @json.from_json(call.arguments)
      let id = questions.request(
        call.session,
        payload,
        run_id?=owner(call.session),
      )
      changed()
      [Text(@wire.question_receipt(id).stringify())]
    },
  }
}
