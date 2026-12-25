///|
/// Encodes a DeepSeek V4 request for OpenRouter directly.
pub fn openrouter_encode_chat_request(
  model~ : DsVariant,
  thinking~ : ThinkingMode,
  tools~ : Array[ToolDefinition] = [],
  stream~ : Bool = false,
  response_format? : ResponseFormat,
  messages : Array[ChatMessage],
) -> Json raise ChatMessageError {
  for message in messages {
    message.validate_content()
  }
  let model = match model {
    V4Flash => "deepseek/deepseek-v4.1-flash"
    V4Pro => "deepseek/deepseek-v4-pro"
  }
  let effort = match thinking {
    No => "none"
    Low => "low"
    High => "high"
    Max => "max"
  }
  Json(
    Map(
      [
        ("model", Json(model)),
        ("messages", Json(messages)),
        ("stream", Json(stream)),
        ("reasoning", { "effort": effort }),
        ..optional_request_fields(tools, stream, response_format),
      ],
    ),
  )
}
