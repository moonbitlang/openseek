///|
priv struct ResponsesToolCall {
  mut item_id : String
  mut call_id : String
  mut name : String
  arguments : StringBuilder
  mut final_arguments : String?
}

///|
fn ResponsesToolCall::set_final_arguments(
  self : ResponsesToolCall,
  arguments : String,
) -> Unit {
  if !arguments.is_empty() ||
    (self.final_arguments is None && self.arguments.is_empty()) {
    self.final_arguments = Some(arguments)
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
  mut content : StringBuilder
  reasoning_content : StringBuilder
  tool_calls : Array[ResponsesToolCall]
  mut last_reasoning_key : String?
  mut usage : Json?
}

///|
fn ResponsesStreamAccumulator::new() -> ResponsesStreamAccumulator {
  {
    content: StringBuilder(),
    reasoning_content: StringBuilder(),
    tool_calls: [],
    last_reasoning_key: None,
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
  call_id~ : String = "",
) -> ResponsesToolCall {
  if !item_id.is_empty() {
    for call in self.tool_calls {
      if call.item_id == item_id {
        return call
      }
    }
  }
  if !call_id.is_empty() {
    for call in self.tool_calls {
      if call.call_id == call_id {
        if call.item_id.is_empty() && !item_id.is_empty() {
          call.item_id = item_id
        }
        return call
      }
    }
  }
  let created : ResponsesToolCall = {
    item_id,
    call_id,
    name: "",
    arguments: StringBuilder(),
    final_arguments: None,
  }
  self.tool_calls.push(created)
  created
}

///|
fn ResponsesStreamAccumulator::upsert_function_call(
  self : ResponsesStreamAccumulator,
  item : Json,
  is_done~ : Bool,
) -> ResponsesToolCall? {
  guard item is { "type": String("function_call"), .. } else { return None }
  let item_id = match item {
    { "id": String(id), .. } => id
    _ => ""
  }
  let call_id = match item {
    { "call_id": String(cid), .. } => cid
    _ => ""
  }
  let call = self.find_or_create_tool_call(item_id~, call_id~)
  if !call_id.is_empty() {
    call.call_id = call_id
  }
  if item is { "name": String(name), .. } && !name.is_empty() {
    call.name = name
  }
  if item is { "arguments": String(arguments), .. } {
    if is_done {
      call.set_final_arguments(arguments)
    } else if !arguments.is_empty() && call.arguments.is_empty() {
      call.arguments.write_string(arguments)
    }
  }
  Some(call)
}

///|
fn decode_responses_usage_json(json : Json) -> Json? {
  guard json is Object(fields) else { return None }
  fn int_field(key : String) -> Int32 {
    match fields.get(key) {
      Some(Number(v, ..)) => v.to_int()
      _ => 0
    }
  }
  let prompt_tokens = int_field("input_tokens")
  let completion_tokens = int_field("output_tokens")
  let total_tokens = match fields.get("total_tokens") {
    Some(Number(v, ..)) => v.to_int()
    _ => prompt_tokens + completion_tokens
  }
  let cached_tokens = match fields.get("input_tokens_details") {
    Some(Object({ "cached_tokens": Number(v, ..), .. })) => v.to_int()
    _ => 0
  }
  Some({
    "prompt_tokens": Json(prompt_tokens),
    "completion_tokens": Json(completion_tokens),
    "total_tokens": Json(total_tokens),
    "prompt_cache_hit_tokens": Json(cached_tokens),
    "prompt_cache_miss_tokens": Json((prompt_tokens - cached_tokens).max(0)),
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
    { "code": String(c), .. } if !c.is_blank() => Some(c)
    _ => None
  }
  let err_type = match err_obj {
    { "type": String(t), .. } if !t.is_blank() => Some(t)
    _ => None
  }
  let message = match err_obj {
    { "message": String(m), .. } if !m.is_blank() => m
    _ =>
      match (code, err_type) {
        (Some(c), _) => c
        (None, Some(t)) => t
        (None, None) => json.stringify()
      }
  }
  let retry_status : Int32? = match (code, err_type) {
    (Some("rate_limit_exceeded"), _) | (_, Some("rate_limit_exceeded")) =>
      Some(429)
    (Some("server_error"), _) | (_, Some("server_error")) => Some(500)
    _ => None
  }
  (retry_status, message)
}

///|
async fn apply_responses_event(
  acc : ResponsesStreamAccumulator,
  json : Json,
  sse_event~ : String?,
  on_output_emitted~ : () -> Unit,
  on_content_delta~ : async (String) -> Unit,
  on_reasoning_delta~ : async (String) -> Unit,
) -> Bool {
  let event_type : String = match sse_event {
    Some("error") => "error"
    _ =>
      match json {
        { "type": String(t), .. } if !t.is_blank() => t
        _ =>
          match sse_event {
            Some(ev) => ev
            None =>
              if json is { "error": Object(_), .. } {
                "error"
              } else {
                return false
              }
          }
      }
  }
  let item_id = match json {
    { "item_id": String(id), .. } => id
    _ => ""
  }
  match event_type {
    "response.output_text.delta" | "response.refusal.delta" => {
      if json is { "delta": String(delta), .. } && !delta.is_empty() {
        acc.content.write_string(delta)
        on_output_emitted()
        on_content_delta(delta)
      }
      false
    }
    "response.reasoning_summary_text.delta" | "response.reasoning_text.delta" => {
      if json is { "delta": String(delta), .. } && !delta.is_empty() {
        let part_idx = match json {
          { "summary_index": Number(idx, ..), .. } => "s:\{idx.to_int()}"
          { "content_index": Number(idx, ..), .. } => "c:\{idx.to_int()}"
          _ => ""
        }
        let key = "\{event_type}:\{item_id}:\{part_idx}"
        if acc.last_reasoning_key is Some(prev) &&
          prev != key &&
          !acc.reasoning_content.is_empty() {
          acc.reasoning_content.write_string("\n\n")
          on_output_emitted()
          on_reasoning_delta("\n\n")
        }
        acc.last_reasoning_key = Some(key)
        acc.reasoning_content.write_string(delta)
        on_output_emitted()
        on_reasoning_delta(delta)
      }
      false
    }
    "response.output_item.added" => {
      if json is { "item": item, .. } &&
        acc.upsert_function_call(item, is_done=false) is Some(_) {
        on_output_emitted()
      }
      false
    }
    "response.function_call_arguments.delta" => {
      if json is { "delta": String(delta), .. } && !delta.is_empty() {
        let call = acc.find_or_create_tool_call(item_id~)
        call.arguments.write_string(delta)
        on_output_emitted()
      }
      false
    }
    "response.function_call_arguments.done" => {
      if json is { "arguments": String(arguments), .. } {
        let call = acc.find_or_create_tool_call(item_id~)
        if json is { "name": String(name), .. } && !name.is_empty() {
          call.name = name
        }
        call.set_final_arguments(arguments)
        on_output_emitted()
      }
      false
    }
    "response.output_item.done" => {
      if json is { "item": item, .. } &&
        acc.upsert_function_call(item, is_done=true) is Some(_) {
        on_output_emitted()
      }
      false
    }
    "response.completed" | "response.done" => {
      if json is { "response": resp_json, .. } {
        if resp_json is { "status": String(status), .. } {
          match status {
            "failed" => {
              let (retry_status, msg) = responses_error_status_and_message(json)
              match retry_status {
                Some(code) => raise HttpStatusError(code, msg)
                None => fail("OpenAI Responses error: \{msg}")
              }
            }
            "incomplete" => {
              let reason = match resp_json {
                { "incomplete_details": { "reason": String(r), .. }, .. } if !r.is_blank() =>
                  r
                _ => "unknown"
              }
              fail("OpenAI Responses incomplete: \{reason}")
            }
            "cancelled" => fail("OpenAI Responses cancelled")
            _ => ()
          }
        }
        if resp_json is { "usage": usage_json, .. } &&
          decode_responses_usage_json(usage_json) is Some(usage) {
          acc.usage = Some(usage)
        }
        if resp_json is { "output": Array(items), .. } {
          let ordered_calls : Array[ResponsesToolCall] = []
          let snapshot_text = StringBuilder()
          for item in items {
            if acc.upsert_function_call(item, is_done=true) is Some(call) {
              on_output_emitted()
              if !ordered_calls.any(existing => physical_equal(existing, call)) {
                ordered_calls.push(call)
              }
            }
            if item
              is { "type": String("message"), "content": Array(parts), .. } {
              for part in parts {
                match part {
                  { "type": String("output_text"), "text": String(t), .. } if !t.is_empty() =>
                    snapshot_text.write_string(t)
                  { "type": String("refusal"), "refusal": String(r), .. } if !r.is_empty() =>
                    snapshot_text.write_string(r)
                  _ => ()
                }
              }
            }
          }
          if !ordered_calls.is_empty() {
            for call in acc.tool_calls {
              if !ordered_calls.any(existing => physical_equal(existing, call)) {
                ordered_calls.push(call)
              }
            }
            acc.tool_calls.clear()
            acc.tool_calls.append(ordered_calls)
          }
          let final_text = snapshot_text.to_string()
          if !final_text.is_empty() {
            let streamed = acc.content.to_string()
            if final_text != streamed {
              if final_text.strip_prefix(streamed) is Some(suffix) {
                let tail = suffix.to_owned()
                if !tail.is_empty() {
                  acc.content.write_string(tail)
                  on_output_emitted()
                  on_content_delta(tail)
                }
              } else {
                let replacement = StringBuilder()
                replacement.write_string(final_text)
                acc.content = replacement
                on_output_emitted()
              }
            }
          }
        }
      }
      true
    }
    "response.incomplete" => {
      let reason = match json {
        {
          "response": { "incomplete_details": { "reason": String(r), .. }, .. },
          ..
        } if !r.is_blank() => r
        _ => "unknown"
      }
      fail("OpenAI Responses incomplete: \{reason}")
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
async fn read_responses_stream(
  reader : @http.Client,
  progress : RequestProgress,
  attempt : AttemptUsage,
  output_emitted~ : Ref[Bool],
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
  let on_output_emitted = () => output_emitted.val = true
  let acc = ResponsesStreamAccumulator::new()
  let data_lines : Array[String] = []
  let mut current_event : String? = None
  async fn flush() -> Bool {
    sse.buffered_data = false
    let ev = current_event
    current_event = None
    if data_lines.is_empty() {
      return false
    }
    let data = "\{data_lines.join("\n").trim()}"
    data_lines.clear()
    sse.event_count += 1
    sse.last_event_at = Some(@async.now())
    if data == "[DONE]" {
      return true
    }
    let parsed = @json.parse(data) catch {
      error =>
        fail("OpenAI Responses stream decode error: \{error}; data: \{data}")
    }
    if parsed is { "response": { "usage": usage, .. }, .. } {
      attempt.observe(usage, responses=true)
    }
    apply_responses_event(
      acc,
      parsed,
      sse_event=ev,
      on_output_emitted~,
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
        } else if raw.strip_prefix("event:") is Some(rest) {
          let name = rest.trim().to_owned()
          current_event = if name.is_empty() { None } else { Some(name) }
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
