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
  content : StringBuilder
  reasoning_content : StringBuilder
  tool_calls : Array[ResponsesToolCall]
  streamed_text_keys : Map[String, Bool]
  message_item_ids : Map[Int32, String]
  mut unkeyed_text_streamed : Bool
  mut last_reasoning_key : String?
  mut usage : Json?
}

///|
fn ResponsesStreamAccumulator::new() -> ResponsesStreamAccumulator {
  {
    content: StringBuilder(),
    reasoning_content: StringBuilder(),
    tool_calls: [],
    streamed_text_keys: Map([]),
    message_item_ids: Map([]),
    unkeyed_text_streamed: false,
    last_reasoning_key: None,
    usage: None,
  }
}

///|
fn ResponsesStreamAccumulator::response(
  self : ResponsesStreamAccumulator,
) -> @deepseek.ChatResponse raise {
  let reasoning_content = self.reasoning_content.to_string()
  let ordered_calls : Array[(Int32, ResponsesToolCall)] = []
  for arrival, call in self.tool_calls {
    ordered_calls.push((arrival, call))
  }
  ordered_calls.sort_by((a, b) => {
    match (a.1.output_index, b.1.output_index) {
      (Some(ia), Some(ib)) => {
        let cmp = ia.compare(ib)
        if cmp != 0 {
          cmp
        } else {
          a.0.compare(b.0)
        }
      }
      (Some(_), None) => -1
      (None, Some(_)) => 1
      (None, None) => a.0.compare(b.0)
    }
  })
  let message = Json(
    Map(
      [
        ("content", Json(self.content.to_string())),
        ..if reasoning_content != "" {
          [("reasoning_content", Json(reasoning_content))]
        },
        ..if ordered_calls.length() > 0 {
          [
            (
              "tool_calls",
              ([ for entry in ordered_calls => entry.1.to_json() ] : Json),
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
  call_id~ : String = "",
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
  if !call_id.is_empty() {
    for call in self.tool_calls {
      if call.call_id == call_id {
        if call.item_id.is_empty() && !item_id.is_empty() {
          call.item_id = item_id
        }
        if call.output_index is None && output_index is Some(_) {
          call.output_index = output_index
        }
        return call
      }
    }
  }
  if output_index is Some(idx) {
    for call in self.tool_calls {
      let id_compatible = call.item_id.is_empty() ||
        item_id.is_empty() ||
        call.item_id == item_id
      let call_id_compatible = call.call_id.is_empty() ||
        call_id.is_empty() ||
        call.call_id == call_id
      if call.output_index == Some(idx) && id_compatible && call_id_compatible {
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
) -> Bool {
  guard item is { "type": String("function_call"), .. } else { return false }
  let item_id = match item {
    { "id": String(id), .. } => id
    _ => ""
  }
  let call_id = match item {
    { "call_id": String(cid), .. } => cid
    _ => ""
  }
  let call = self.find_or_create_tool_call(item_id~, output_index~, call_id~)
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
  true
}

///|
fn text_part_key(
  item_id~ : String,
  output_index~ : Int32?,
  content_index~ : Int32?,
) -> String? {
  let item_part = if !item_id.is_empty() {
    Some("id:\{item_id}")
  } else if output_index is Some(idx) {
    Some("out:\{idx}")
  } else {
    None
  }
  match item_part {
    Some(base) =>
      match content_index {
        Some(cidx) => Some("\{base}:part:\{cidx}")
        None => Some(base)
      }
    None => None
  }
}

///|
fn ResponsesStreamAccumulator::item_has_streamed_text(
  self : ResponsesStreamAccumulator,
  item_id~ : String,
  output_index~ : Int32?,
  part_index~ : Int32,
) -> Bool {
  if self.unkeyed_text_streamed {
    return true
  }
  let resolved_id = if !item_id.is_empty() {
    item_id
  } else if output_index is Some(idx) {
    self.message_item_ids.get(idx).unwrap_or("")
  } else {
    ""
  }
  if !resolved_id.is_empty() {
    let prefix = "id:\{resolved_id}"
    if self.streamed_text_keys.contains(prefix) ||
      self.streamed_text_keys.contains("\{prefix}:part:\{part_index}") {
      return true
    }
  }
  if output_index is Some(idx) {
    let idx_compatible = resolved_id.is_empty() ||
      (match self.message_item_ids.get(idx) {
        None => true
        Some(recorded_id) => recorded_id == resolved_id
      })
    if idx_compatible {
      let prefix = "out:\{idx}"
      if self.streamed_text_keys.contains(prefix) ||
        self.streamed_text_keys.contains("\{prefix}:part:\{part_index}") {
        return true
      }
    }
  }
  false
}

///|
fn ResponsesStreamAccumulator::mark_streamed_text(
  self : ResponsesStreamAccumulator,
  item_id~ : String,
  output_index~ : Int32?,
  content_index~ : Int32?,
) -> Unit {
  let resolved_id = if !item_id.is_empty() {
    item_id
  } else if output_index is Some(idx) {
    self.message_item_ids.get(idx).unwrap_or("")
  } else {
    ""
  }
  if resolved_id.is_empty() && output_index is None {
    self.unkeyed_text_streamed = true
    return
  }
  if !resolved_id.is_empty() && output_index is Some(idx) {
    self.message_item_ids[idx] = resolved_id
  }
  if text_part_key(item_id=resolved_id, output_index~, content_index~)
    is Some(key) {
    self.streamed_text_keys[key] = true
  }
  if !resolved_id.is_empty() && output_index is Some(idx) {
    if text_part_key(item_id="", output_index=Some(idx), content_index~)
      is Some(idx_key) {
      self.streamed_text_keys[idx_key] = true
    }
  }
}

///|
async fn ResponsesStreamAccumulator::reconcile_message_item(
  self : ResponsesStreamAccumulator,
  item : Json,
  output_index~ : Int32?,
  on_output_emitted~ : () -> Unit,
  on_content_delta~ : async (String) -> Unit,
) -> Unit {
  guard item is { "type": String("message"), "content": Array(parts), .. } else {
    return
  }
  let item_id = match item {
    { "id": String(id), .. } => id
    _ => ""
  }
  for part_index, part in parts {
    if self.item_has_streamed_text(item_id~, output_index~, part_index~) {
      continue
    }
    let text : String? = match part {
      { "type": String("output_text"), "text": String(text), .. } if !text.is_empty() =>
        Some(text)
      { "type": String("refusal"), "refusal": String(refusal), .. } if !refusal.is_empty() =>
        Some(refusal)
      _ => None
    }
    if text is Some(text) {
      self.mark_streamed_text(
        item_id~,
        output_index~,
        content_index=Some(part_index),
      )
      self.content.write_string(text)
      on_output_emitted()
      on_content_delta(text)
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
    { "code": String(c), .. } if !c.is_blank() => Some(c)
    _ => None
  }
  let err_type = match err_obj {
    { "type": String(t), .. } if !t.is_blank() => Some(t)
    _ => None
  }
  let kind = match code {
    Some(_) => code
    None => err_type
  }
  let message = match err_obj {
    { "message": String(m), .. } if !m.is_blank() => m
    _ =>
      match kind {
        Some(k) => k
        None => json.stringify()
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
fn sse_event_name(line : String) -> String? {
  guard line.has_prefix("event:") else { return None }
  let name = line[6:].trim().to_owned()
  if name.is_empty() {
    None
  } else {
    Some(name)
  }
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
  let output_index : Int32? = match json {
    { "output_index": Number(idx, ..), .. } => Some(idx.to_int())
    _ => None
  }
  let content_index : Int32? = match json {
    { "content_index": Number(idx, ..), .. } => Some(idx.to_int())
    _ => None
  }
  let item_id = match json {
    { "item_id": String(id), .. } => id
    _ => ""
  }
  match event_type {
    "response.output_text.delta" | "response.refusal.delta" => {
      if json is { "delta": String(delta), .. } && !delta.is_empty() {
        acc.mark_streamed_text(item_id~, output_index~, content_index~)
        acc.content.write_string(delta)
        on_output_emitted()
        on_content_delta(delta)
      }
      false
    }
    "response.output_text.done" | "response.refusal.done" => {
      let part_index = content_index.unwrap_or(0)
      if !acc.item_has_streamed_text(item_id~, output_index~, part_index~) {
        let text : String? = match json {
          { "text": String(t), .. } if !t.is_empty() => Some(t)
          { "refusal": String(r), .. } if !r.is_empty() => Some(r)
          _ => None
        }
        if text is Some(text) {
          acc.mark_streamed_text(
            item_id~,
            output_index~,
            content_index=Some(part_index),
          )
          acc.content.write_string(text)
          on_output_emitted()
          on_content_delta(text)
        }
      }
      false
    }
    "response.reasoning_summary_text.delta" | "response.reasoning_text.delta" => {
      if json is { "delta": String(delta), .. } && !delta.is_empty() {
        let summary_index = match json {
          { "summary_index": Number(idx, ..), .. } => "\{idx.to_int()}"
          _ => ""
        }
        let out_key = match output_index {
          Some(idx) => "\{idx}"
          None => ""
        }
        let content_key = match content_index {
          Some(idx) => "\{idx}"
          None => ""
        }
        let key = "\{event_type}:\{item_id}:\{out_key}:\{summary_index}:\{content_key}"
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
      if json is { "item": item, .. } {
        if item is { "type": String("message"), "id": String(id), .. } &&
          !id.is_empty() &&
          output_index is Some(idx) {
          acc.message_item_ids[idx] = id
        }
        if acc.upsert_function_call_item(item, output_index~, is_done=false) {
          on_output_emitted()
        }
      }
      false
    }
    "response.function_call_arguments.delta" => {
      if json is { "delta": String(delta), .. } && !delta.is_empty() {
        let call = acc.find_or_create_tool_call(item_id~, output_index~)
        call.arguments.write_string(delta)
        on_output_emitted()
      }
      false
    }
    "response.function_call_arguments.done" => {
      if json is { "arguments": String(arguments), .. } {
        let call = acc.find_or_create_tool_call(item_id~, output_index~)
        if json is { "name": String(name), .. } && !name.is_empty() {
          call.name = name
        }
        call.set_final_arguments(arguments)
        on_output_emitted()
      }
      false
    }
    "response.output_item.done" => {
      if json is { "item": item, .. } {
        if acc.upsert_function_call_item(item, output_index~, is_done=true) {
          on_output_emitted()
        }
        acc.reconcile_message_item(
          item,
          output_index~,
          on_output_emitted~,
          on_content_delta~,
        )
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
                { "incomplete_details": { "reason": String(reason), .. }, .. } if !reason.is_blank() =>
                  reason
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
          for idx, item in items {
            if acc.upsert_function_call_item(
                item,
                output_index=Some(idx),
                is_done=true,
              ) {
              on_output_emitted()
            }
            acc.reconcile_message_item(
              item,
              output_index=Some(idx),
              on_output_emitted~,
              on_content_delta~,
            )
          }
        }
      }
      true
    }
    "response.incomplete" => {
      let reason = match json {
        {
          "response": {
            "incomplete_details": { "reason": String(reason), .. },
            ..
          },
          ..
        } if !reason.is_blank() => reason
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
async fn flush_responses_sse_event(
  acc : ResponsesStreamAccumulator,
  data_lines : Array[String],
  sse_event~ : String?,
  on_stream_event~ : () -> Unit,
  on_output_emitted~ : () -> Unit,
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
  apply_responses_event(
    acc,
    parsed,
    sse_event~,
    on_output_emitted~,
    on_content_delta~,
    on_reasoning_delta~,
  )
}

///|
async fn read_responses_stream(
  reader : @http.Client,
  progress : RequestProgress,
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
  let on_stream_event = () => {
    sse.event_count += 1
    sse.last_event_at = Some(@async.now())
  }
  let on_output_emitted = () => output_emitted.val = true
  let acc = ResponsesStreamAccumulator::new()
  let data_lines : Array[String] = []
  let mut current_event : String? = None
  async fn flush() -> Bool {
    sse.buffered_data = false
    let ev = current_event
    current_event = None
    flush_responses_sse_event(
      acc,
      data_lines,
      sse_event=ev,
      on_stream_event~,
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
        } else if raw.has_prefix("event:") {
          current_event = sse_event_name(raw)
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
