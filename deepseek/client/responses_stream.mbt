///|
priv struct ResponsesToolCall {
  mut item_id : String
  mut output_index : Int32?
  mut call_id : String
  mut name : String
  arguments : StringBuilder
  mut final_arguments : String?
}

///|
fn ResponsesToolCall::new(
  item_id~ : String,
  output_index~ : Int32?,
) -> ResponsesToolCall {
  {
    item_id,
    output_index,
    call_id: "",
    name: "",
    arguments: StringBuilder(),
    final_arguments: None,
  }
}

///|
fn ResponsesToolCall::to_json(self : ResponsesToolCall) -> Json {
  let id = if !self.call_id.is_empty() { self.call_id } else { self.item_id }
  let args = match self.final_arguments {
    Some(final_args) => final_args
    None => self.arguments.to_string()
  }
  {
    "id": id,
    "type": "function",
    "function": { "name": self.name, "arguments": args },
  }
}

///|
priv struct ResponsesStreamAccumulator {
  content : StringBuilder
  reasoning_content : StringBuilder
  tool_calls : Array[ResponsesToolCall]
  mut usage : Json?
}

///|
fn ResponsesStreamAccumulator::new() -> ResponsesStreamAccumulator {
  {
    content: StringBuilder(),
    reasoning_content: StringBuilder(),
    tool_calls: [],
    usage: None,
  }
}

///|
fn ResponsesStreamAccumulator::response(
  self : ResponsesStreamAccumulator,
) -> @deepseek.ChatResponse raise {
  let reasoning_content = self.reasoning_content.to_string()
  let message = Json(
    Map(
      [
        ("content", Json(self.content.to_string())),
        ..if reasoning_content != "" {
          [("reasoning_content", Json(reasoning_content))]
        },
        ..if self.tool_calls.length() > 0 {
          [
            (
              "tool_calls",
              ([ for call in self.tool_calls => call.to_json() ] : Json),
            ),
          ]
        },
      ],
    ),
  )
  let envelope = Json(
    Map(
      [
        ("choices", ([({ "message": message } : Json)] : Json)),
        ..if self.usage is Some(usage) {
          [("usage", usage)]
        },
      ],
    ),
  )
  @json.from_json(envelope)
}

///|
fn ResponsesStreamAccumulator::find_or_create_tool_call(
  self : ResponsesStreamAccumulator,
  item_id~ : String,
  output_index~ : Int32?,
) -> ResponsesToolCall {
  if !item_id.is_empty() {
    for call in self.tool_calls {
      if call.item_id == item_id {
        if call.output_index is None && output_index is Some(_) {
          call.output_index = output_index
        }
        return call
      }
    }
  }
  if output_index is Some(idx) {
    for call in self.tool_calls {
      if call.output_index == Some(idx) {
        if call.item_id.is_empty() && !item_id.is_empty() {
          call.item_id = item_id
        }
        return call
      }
    }
  }
  let created = ResponsesToolCall::new(item_id~, output_index~)
  self.tool_calls.push(created)
  created
}

///|
fn ResponsesStreamAccumulator::upsert_function_call_item(
  self : ResponsesStreamAccumulator,
  item : Json,
  output_index~ : Int32?,
  is_done~ : Bool,
) -> Unit {
  guard item is { "type": String("function_call"), .. } else { return }
  let item_id = match item {
    { "id": String(id), .. } => id
    _ => ""
  }
  let call = self.find_or_create_tool_call(item_id~, output_index~)
  if item is { "call_id": String(call_id), .. } && !call_id.is_empty() {
    call.call_id = call_id
  }
  if item is { "name": String(name), .. } && !name.is_empty() {
    call.name = name
  }
  if item is { "arguments": String(arguments), .. } {
    if is_done {
      call.final_arguments = Some(arguments)
    } else if !arguments.is_empty() && call.arguments.is_empty() {
      call.arguments.write_string(arguments)
    }
  }
}

///|
fn json_int_field(obj : Map[String, Json], key : String) -> Int32? {
  match obj.get(key) {
    Some(Number(value, ..)) => Some(value.to_int())
    _ => None
  }
}

///|
fn decode_responses_usage_json(json : Json) -> Json? {
  guard json is Object(fields) else { return None }
  let prompt_tokens = json_int_field(fields, "input_tokens").unwrap_or(0)
  let completion_tokens = json_int_field(fields, "output_tokens").unwrap_or(0)
  let total_tokens = json_int_field(fields, "total_tokens").unwrap_or(
    prompt_tokens + completion_tokens,
  )
  let cached_tokens = match fields.get("input_tokens_details") {
    Some(Object(details)) =>
      json_int_field(details, "cached_tokens").unwrap_or(0)
    _ => 0
  }
  let miss_tokens = (prompt_tokens - cached_tokens).max(0)
  Some({
    "prompt_tokens": Json(prompt_tokens),
    "completion_tokens": Json(completion_tokens),
    "total_tokens": Json(total_tokens),
    "prompt_cache_hit_tokens": Json(cached_tokens),
    "prompt_cache_miss_tokens": Json(miss_tokens),
  })
}

///|
fn responses_error_status_and_message(json : Json) -> (Int32?, String) {
  let err_obj : Json = match json {
    { "response": { "error": Object(_) as e, .. }, .. } => e
    { "error": Object(_) as e, .. } => e
    _ => json
  }
  let code = match err_obj {
    { "code": String(c), .. } => Some(c)
    _ => None
  }
  let message = match err_obj {
    { "message": String(m), .. } if !m.is_blank() => m
    _ =>
      match code {
        Some(c) => c
        None => json.stringify()
      }
  }
  let retry_status : Int32? = match code {
    Some("rate_limit_exceeded") => Some(429)
    Some("server_error") => Some(500)
    _ => None
  }
  (retry_status, message)
}

///|
async fn apply_responses_event(
  acc : ResponsesStreamAccumulator,
  json : Json,
  on_content_delta~ : async (String) -> Unit,
  on_reasoning_delta~ : async (String) -> Unit,
) -> Bool {
  guard json is { "type": String(event_type), .. } else { return false }
  let output_index : Int32? = match json {
    { "output_index": Number(idx, ..), .. } => Some(idx.to_int())
    _ => None
  }
  match event_type {
    "response.output_text.delta" => {
      if json is { "delta": String(delta), .. } && !delta.is_empty() {
        acc.content.write_string(delta)
        on_content_delta(delta)
      }
      false
    }
    "response.reasoning_summary_text.delta" | "response.reasoning_text.delta" => {
      if json is { "delta": String(delta), .. } && !delta.is_empty() {
        acc.reasoning_content.write_string(delta)
        on_reasoning_delta(delta)
      }
      false
    }
    "response.output_item.added" => {
      if json is { "item": item, .. } {
        acc.upsert_function_call_item(item, output_index~, is_done=false)
      }
      false
    }
    "response.function_call_arguments.delta" => {
      if json is { "delta": String(delta), .. } && !delta.is_empty() {
        let item_id = match json {
          { "item_id": String(id), .. } => id
          _ => ""
        }
        let call = acc.find_or_create_tool_call(item_id~, output_index~)
        call.arguments.write_string(delta)
      }
      false
    }
    "response.function_call_arguments.done" => {
      if json is { "arguments": String(arguments), .. } {
        let item_id = match json {
          { "item_id": String(id), .. } => id
          _ => ""
        }
        let call = acc.find_or_create_tool_call(item_id~, output_index~)
        call.final_arguments = Some(arguments)
      }
      false
    }
    "response.output_item.done" => {
      if json is { "item": item, .. } {
        acc.upsert_function_call_item(item, output_index~, is_done=true)
        if acc.content.is_empty() &&
          item is { "type": String("message"), "content": Array(parts), .. } {
          for part in parts {
            if part
              is { "type": String("output_text"), "text": String(text), .. } &&
              !text.is_empty() {
              acc.content.write_string(text)
              on_content_delta(text)
            }
          }
        }
      }
      false
    }
    "response.completed" | "response.done" | "response.incomplete" => {
      if json is { "response": resp_json, .. } {
        if resp_json is { "usage": usage_json, .. } &&
          decode_responses_usage_json(usage_json) is Some(usage) {
          acc.usage = Some(usage)
        }
        if acc.tool_calls.is_empty() &&
          resp_json is { "output": Array(items), .. } {
          for idx, item in items {
            acc.upsert_function_call_item(
              item,
              output_index=Some(idx),
              is_done=true,
            )
          }
        }
      }
      true
    }
    "response.failed" | "error" => {
      let (retry_status, msg) = responses_error_status_and_message(json)
      match retry_status {
        Some(status) => raise HttpStatusError(status, msg)
        None => fail("OpenAI Responses error: \{msg}")
      }
    }
    _ => false
  }
}

///|
async fn flush_responses_sse_event(
  acc : ResponsesStreamAccumulator,
  data_lines : Array[String],
  on_stream_event~ : () -> Unit,
  on_content_delta~ : async (String) -> Unit,
  on_reasoning_delta~ : async (String) -> Unit,
) -> Bool {
  if data_lines.length() == 0 {
    return false
  }
  let data = "\{data_lines.join("\n").trim()}"
  data_lines.clear()
  on_stream_event()
  if data == "[DONE]" {
    return true
  }
  let parsed = @json.parse(data) catch {
    error =>
      fail("OpenAI Responses stream decode error: \{error}; data: \{data}")
  }
  apply_responses_event(acc, parsed, on_content_delta~, on_reasoning_delta~)
}

///|
async fn read_responses_stream(
  reader : @http.Client,
  progress : RequestProgress,
  idle_timeout_ms~ : Int32,
  on_content_delta~ : async (String) -> Unit,
  on_reasoning_delta~ : async (String) -> Unit,
) -> @deepseek.ChatResponse {
  let sse : SseProgress = {
    event_count: 0,
    last_event_at: None,
    buffered_data: false,
  }
  progress.phase = Sse(sse)
  let on_stream_event = () => {
    sse.event_count += 1
    sse.last_event_at = Some(@async.now())
  }
  let acc = ResponsesStreamAccumulator::new()
  let data_lines : Array[String] = []
  async fn flush() -> Bool {
    sse.buffered_data = false
    flush_responses_sse_event(
      acc,
      data_lines,
      on_stream_event~,
      on_content_delta~,
      on_reasoning_delta~,
    )
  }
  for ;; {
    let error : RetryableApiError = match
      read_stream_line(reader, idle_timeout_ms) {
      Some(Some(raw)) => {
        let trimmed = raw.trim()
        if trimmed.is_empty() {
          if flush() {
            break
          }
        } else if sse_data_fragment(raw) is Some(data) {
          data_lines.push(data)
          sse.buffered_data = true
        }
        continue
      }
      Some(None) => StreamEnded
      None => IdleTimeout("OpenAI Responses stream", idle_timeout_ms)
    }
    if flush() {
      break
    }
    raise error
  }
  progress.phase = Decode(
    event_count=sse.event_count,
    last_event_at=sse.last_event_at,
  )
  acc.response() catch {
    error => fail("OpenAI Responses stream response decode error: \{error}")
  }
}
