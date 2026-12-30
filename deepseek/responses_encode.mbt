///|
const DefaultResponsesInstructions : String = "You are a helpful coding assistant."

///|
fn encode_responses_content_parts(
  role : Role,
  content : Content,
) -> Array[Json] raise ChatMessageError {
  let parts : Array[Json] = []
  for part in content {
    match part {
      Text(text) => parts.push({ "type": "input_text", "text": Json(text) })
      ImageUrl(url~) =>
        parts.push({
          "type": "input_image",
          "image_url": Json(url),
          "detail": "auto",
        })
      File(_) => raise FileContentNotAllowed(role)
    }
  }
  parts
}

///|
fn encode_responses_tool(tool : ToolDefinition) -> Json {
  {
    "type": "function",
    "name": Json(tool.name),
    "description": Json(tool.description),
    "parameters": tool.parameters,
    "strict": Json(tool.strict),
  }
}

///|
fn responses_reasoning_effort(
  thinking : ThinkingMode?,
  reasoning_effort : String?,
) -> String? {
  match reasoning_effort {
    Some(effort) if !effort.is_blank() => Some(effort.trim().to_owned())
    _ =>
      match thinking {
        Some(Low) => Some("low")
        Some(High) => Some("high")
        Some(Max) => Some("xhigh")
        Some(No) | None => None
      }
  }
}

///|
/// Encodes chat messages, tools, and options into an OpenAI Codex Responses API
/// request body (`store: false`, `stream: true`).
///
/// System messages are concatenated into top-level `instructions` (with a
/// non-empty fallback required by the ChatGPT Codex backend). Assistant tool
/// calls become `function_call` input items, tool messages become
/// `function_call_output` items, and inline images map to `input_image` parts.
/// DeepSeek `File` parts are rejected with `FileContentNotAllowed`.
pub fn encode_responses_request(
  tools~ : Array[ToolDefinition] = [],
  thinking? : ThinkingMode,
  reasoning_effort? : String,
  response_format? : ResponseFormat,
  model~ : Model,
  messages : Array[ChatMessage],
) -> Json raise ChatMessageError {
  let system_parts : Array[String] = []
  let input : Array[Json] = []
  for message in messages {
    message.validate_content()
    match message.role {
      System => {
        let text = message.content.text()
        if !text.is_blank() {
          system_parts.push(text)
        }
      }
      User => {
        let parts = encode_responses_content_parts(User, message.content)
        let content : Array[Json] = if parts.is_empty() {
          [{ "type": "input_text", "text": "" }]
        } else {
          parts
        }
        input.push({ "role": "user", "content": Json(content) })
      }
      Assistant => {
        let text = message.content.text()
        if !text.is_empty() {
          input.push({
            "type": "message",
            "role": "assistant",
            "content": [
              {
                "type": "output_text",
                "text": Json(text),
                "annotations": ([] : Array[Json]),
              },
            ],
          })
        }
        for call in message.tool_calls {
          input.push({
            "type": "function_call",
            "call_id": Json(call.id),
            "name": Json(call.name),
            "arguments": Json(call.arguments),
          })
        }
      }
      Tool(tool_call_id) => {
        let output : Json = if message.content.is_text_only() {
          Json(message.content.text())
        } else {
          Json(encode_responses_content_parts(message.role, message.content))
        }
        input.push({
          "type": "function_call_output",
          "call_id": Json(tool_call_id),
          "output": output,
        })
      }
    }
  }
  let instructions = if system_parts.is_empty() {
    DefaultResponsesInstructions
  } else {
    system_parts.join("\n\n")
  }
  let effort = responses_reasoning_effort(thinking, reasoning_effort)
  Json(
    Map(
      [
        ("model", Json(Show::to_string(model))),
        ("store", Json(false)),
        ("stream", Json(true)),
        ("instructions", Json(instructions)),
        ("input", Json(input)),
        ..if response_format is Some(JsonObject) {
          [("text", ({ "format": { "type": "json_object" } } : Json))]
        },
        ..if tools.length() > 0 {
          [
            (
              "tools",
              ([ for tool in tools => encode_responses_tool(tool) ] : Json),
            ),
            ("tool_choice", Json("auto")),
            ("parallel_tool_calls", Json(true)),
          ]
        },
        ..if effort is Some(effort) {
          let reasoning_json : Json = if effort == "none" {
            { "effort": "none" }
          } else {
            { "effort": Json(effort), "summary": "auto" }
          }
          [("reasoning", reasoning_json)]
        },
      ],
    ),
  )
}
