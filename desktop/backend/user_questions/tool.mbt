///|
pub fn Service::tool(
  questions : Service,
  validate : async (String) -> Unit,
  changed : () -> Unit,
) -> @mcp.Tool {
  {
    name: "ask_user",
    description: "Ask the user questions in this conversation. Supply unique question ids, clear titles, and optional suggested choices; the user can always type their own answer. This is for information and preferences, not permission approval. Returns immediately with the request id and pending status. The answer or skip arrives as a new message in this conversation. Continue independent work. When progress needs the answer, tell the user what is waiting and end your message. Use finish when your work is complete. Finishing or stopping the turn closes its unanswered questions.",
    input_schema: {
      "type": "object",
      "additionalProperties": false,
      "required": ["questions"],
      "properties": {
        "questions": {
          "type": "array",
          "minItems": 1,
          "items": {
            "type": "object",
            "additionalProperties": false,
            "required": ["id", "title"],
            "properties": {
              "id": { "type": "string", "minLength": 1 },
              "title": { "type": "string", "minLength": 1 },
              "options": {
                "type": "array",
                "items": { "type": "string", "minLength": 1 },
              },
            },
          },
        },
      },
    },
    call: call => {
      let payload : @protocol.AskUserPayload = @json.from_json(call.arguments)
      validate(call.session)
      let id = questions.request(call.session, payload)
      changed()
      let receipt : Json = {
        "id": Json(id),
        "status": "pending",
        "answers": null,
      }
      [Text(receipt.stringify())]
    },
  }
}
