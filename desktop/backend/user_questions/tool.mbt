///|
pub fn Service::tool(
  questions : Service,
  owner : (String) -> String? raise,
  changed : () -> Unit,
) -> @mcp.Tool {
  {
    name: "ask_user",
    description: "Ask the user questions in this conversation. Supply unique question ids, clear titles, and optional suggested choices; the user can always type their own answer. This is for information and preferences, not permission approval. Returns immediately with the request id and pending status. The answer or skip arrives as a new message in this conversation. Continue independent work. When further progress needs the answer, call the wait_for_answer tool with the returned id as request_id. Finishing or stopping the turn closes its unanswered questions.",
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
      let id = questions.request(
        call.session,
        payload,
        run_id?=owner(call.session),
      )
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
