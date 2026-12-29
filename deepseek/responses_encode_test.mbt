///|
test "encode_responses_request encodes instructions, multimodal input, tools, and reasoning" {
  let model = @deepseek.Model::Custom("gpt-6.2-sol", context_window=500_000)
  let tool = @deepseek.ToolDefinition("read_file", "Read a file from disk.", {
    "type": "object",
    "properties": { "path": { "type": "string" } },
    "required": ["path"],
  })
  let messages = [
    @deepseek.ChatMessage(System, content=[Text("Be concise.")]),
    ChatMessage(User, content=[
      Text("Look at this screenshot"),
      ImageUrl(url="data:image/png;base64,AAAA"),
    ]),
    ChatMessage(
      Assistant,
      content=[Text("Checking file.")],
      tool_calls=[
        ToolCall(
          id="call_1",
          name="read_file",
          arguments="{\"path\":\"main.mbt\"}",
        ),
      ],
      reasoning_content="ignored by responses replay",
    ),
    ChatMessage(Tool("call_1"), content=[Text("fn main {}")]),
  ]
  let encoded = @deepseek.encode_responses_request(
    model~,
    tools=[tool],
    thinking=High,
    response_format=JsonObject,
    messages,
  )
  json_inspect(encoded, content={
    "model": "gpt-6.2-sol",
    "store": false,
    "stream": true,
    "instructions": "Be concise.",
    "input": [
      {
        "role": "user",
        "content": [
          { "type": "input_text", "text": "Look at this screenshot" },
          {
            "type": "input_image",
            "image_url": "data:image/png;base64,AAAA",
            "detail": "auto",
          },
        ],
      },
      {
        "type": "message",
        "role": "assistant",
        "content": [
          { "type": "output_text", "text": "Checking file.", "annotations": [] },
        ],
      },
      {
        "type": "function_call",
        "call_id": "call_1",
        "name": "read_file",
        "arguments": "{\"path\":\"main.mbt\"}",
      },
      {
        "type": "function_call_output",
        "call_id": "call_1",
        "output": "fn main {}",
      },
    ],
    "text": { "format": { "type": "json_object" } },
    "tools": [
      {
        "type": "function",
        "name": "read_file",
        "description": "Read a file from disk.",
        "parameters": {
          "type": "object",
          "properties": { "path": { "type": "string" } },
          "required": ["path"],
        },
        "strict": false,
      },
    ],
    "tool_choice": "auto",
    "parallel_tool_calls": true,
    "reasoning": { "effort": "high", "summary": "auto" },
  })
}

///|
test "encode_responses_request provides fallback instructions and rejects File parts" {
  let model = @deepseek.Model::Custom("gpt-6.1-terra", context_window=400_000)
  let encoded = @deepseek.encode_responses_request(model~, [
    ChatMessage(User, content=[Text("hi")]),
  ])
  assert_true(
    encoded
    is { "instructions": String(instr), "store": False, "stream": True, .. } &&
    !instr.is_blank(),
  )
  let rejected : Result[Json, Error] = Ok(
    @deepseek.encode_responses_request(model~, [
      ChatMessage(User, content=[File(file_id="file_123")]),
    ]),
  ) catch {
    err => Err(err)
  }
  assert_true(rejected is Err(@deepseek.FileContentNotAllowed(User)))
  let none_effort = @deepseek.encode_responses_request(
    model~,
    reasoning_effort="none",
    [ChatMessage(User, content=[Text("hi")])],
  )
  assert_true(
    none_effort is { "reasoning": { "effort": "none", .. } as reasoning, .. } &&
    !(reasoning is { "summary": _, .. }),
  )
  let low_effort = @deepseek.encode_responses_request(
    model~,
    reasoning_effort="low",
    [ChatMessage(User, content=[Text("hi")])],
  )
  assert_true(
    low_effort
    is { "reasoning": { "effort": "low", "summary": "auto", .. }, .. },
  )
  let low_thinking = @deepseek.encode_responses_request(model~, thinking=Low, [
    ChatMessage(User, content=[Text("hi")]),
  ])
  assert_true(
    low_thinking
    is { "reasoning": { "effort": "low", "summary": "auto", .. }, .. },
  )
}
