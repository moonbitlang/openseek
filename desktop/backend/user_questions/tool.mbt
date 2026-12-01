///|
pub fn Service::tool(
  questions : Service,
  validate : async (String) -> Unit,
  changed : () -> Unit,
) -> @mcp.Tool {
  {
    name: "ask_user",
    description: "Ask the user questions in this conversation. Supply unique question ids, clear titles, and optional suggested choices; the user can always type their own answer. This is for information and preferences, not permission approval. Returns immediately with the request id and pending status. The answer or skip arrives as a new message in this conversation. Continue independent work and wait for the reply before making decisions that depend on it. Questions survive turn completion and frontend reconnects for the lifetime of this host.",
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
