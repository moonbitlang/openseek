// The part of ACP v1 this client reads. Decoding is tolerant: an update kind
// or field it does not know is ignored, because agents add both freely.

///|
/// Where one tool call stands.
#derive(Eq, Debug)
pub(all) enum ToolStatus {
  Pending
  InProgress
  Completed
  Failed
}

///|
fn ToolStatus::parse(value : String) -> ToolStatus? {
  match value {
    "pending" => Some(Pending)
    "in_progress" => Some(InProgress)
    "completed" => Some(Completed)
    "failed" => Some(Failed)
    _ => None
  }
}

///|
/// One piece of what a tool call shows.
#derive(Eq, Debug)
pub(all) enum ToolContent {
  Text(String)
  /// `old_text` is absent for a file the call creates.
  Diff(path~ : String, old_text~ : String?, new_text~ : String)
}

///|
/// A tool call, or a change to one already announced. An absent field leaves
/// what was announced before as it is.
#derive(Eq, Debug)
pub(all) struct ToolCall {
  id : String
  name : String?
  title : String?
  kind : String?
  status : ToolStatus?
  content : Array[ToolContent]?
  raw_input : Json?
  raw_output : Json?
  /// Files the call touches.
  locations : Array[String]
  /// Command output carried under `_meta`, a convention several agents share;
  /// `true` when this text continues what was sent before.
  terminal_output : (String, Bool)?
}

///|
/// One `session/update` notification.
#derive(Eq, Debug)
pub(all) enum Update {
  MessageChunk(String)
  ThoughtChunk(String)
  ToolCall(ToolCall)
  SessionTitle(String)
  Ignored
}

///|
fn string_field(value : Json, key : String) -> String? {
  guard value is Object(fields) && fields.get(key) is Some(String(text)) else {
    return None
  }
  Some(text)
}

///|
/// A content block's text, or a short stand-in for a block that is not text.
fn block_text(block : Json) -> String {
  match block {
    { "type": "text", "text": String(text), .. } => text
    { "type": "resource_link", "uri": String(uri), .. } => uri
    { "type": "resource", "resource": { "text": String(text), .. }, .. } => text
    { "type": String(kind), .. } => "[\{kind}]"
    _ => ""
  }
}

///|
fn parse_tool_content(items : Array[Json]) -> Array[ToolContent] {
  items.filter_map(item => {
    match item {
      { "type": "content", "content": block, .. } =>
        Some(Text(block_text(block)))
      { "type": "diff", "path": String(path), "newText": String(new_text), .. } =>
        Some(Diff(path~, old_text=string_field(item, "oldText"), new_text~))
      _ => None
    }
  })
}

///|
fn parse_tool_call(value : Json) -> ToolCall? {
  guard value is Object(fields) && fields.get("toolCallId") is Some(String(id)) else {
    return None
  }
  let terminal_output = match fields.get("_meta") {
    Some({ "terminal_output_delta": { "data": String(data), .. }, .. }) =>
      Some((data, true))
    Some({ "terminal_output": { "data": String(data), .. }, .. }) =>
      Some((data, true))
    _ => None
  }
  Some({
    id,
    name: string_field(value, "name"),
    title: string_field(value, "title"),
    kind: string_field(value, "kind"),
    status: string_field(value, "status").bind(ToolStatus::parse),
    content: match fields.get("content") {
      Some(Array(items)) => Some(parse_tool_content(items))
      _ => None
    },
    raw_input: fields.get("rawInput").filter(value => !(value is Null)),
    raw_output: fields.get("rawOutput").filter(value => !(value is Null)),
    locations: match fields.get("locations") {
      Some(Array(items)) => items.filter_map(item => string_field(item, "path"))
      _ => []
    },
    terminal_output,
  })
}

///|
/// Decode the `update` member of a `session/update` notification.
pub fn Update::parse(value : Json) -> Update {
  match string_field(value, "sessionUpdate") {
    Some("agent_message_chunk") =>
      match value {
        { "content": block, .. } => MessageChunk(block_text(block))
        _ => Ignored
      }
    Some("agent_thought_chunk") =>
      match value {
        { "content": block, .. } => ThoughtChunk(block_text(block))
        _ => Ignored
      }
    Some("tool_call" | "tool_call_update") =>
      match parse_tool_call(value) {
        Some(call) => ToolCall(call)
        None => Ignored
      }
    Some("session_info_update") =>
      match string_field(value, "title") {
        Some(title) if !title.is_blank() => SessionTitle(title)
        _ => Ignored
      }
    _ => Ignored
  }
}

///|
/// How a prompt turn ended.
#derive(Eq, Debug)
pub(all) enum StopReason {
  EndTurn
  MaxTokens
  MaxTurnRequests
  Refusal
  Cancelled
  Other(String)
}

///|
fn StopReason::parse(value : String) -> StopReason {
  match value {
    "end_turn" => EndTurn
    "max_tokens" => MaxTokens
    "max_turn_requests" => MaxTurnRequests
    "refusal" => Refusal
    "cancelled" => Cancelled
    other => Other(other)
  }
}

///|
/// A permission question, with the answers this client can give.
///
/// `allow_once` is present only when the agent offers exactly one option of
/// that kind. Agents use the kind for grants of different lengths (Codex
/// offers two that last the whole turn), and with several on offer none of
/// them is plainly the one the user was asked about. A standing grant is
/// never kept.
#derive(Eq, Debug)
pub(all) struct PermissionAsk {
  tool : ToolCall
  allow_once : PermissionOption?
  reject_once : PermissionOption?
}

///|
/// An answer the agent offers, in its own words.
#derive(Eq, Debug)
pub(all) struct PermissionOption {
  id : String
  name : String
}

///|
fn PermissionAsk::parse(params : Json) -> PermissionAsk? {
  guard params is { "toolCall": call, "options": Array(options), .. } &&
    parse_tool_call(call) is Some(tool) else {
    return None
  }
  fn offered(kind : String) -> Array[PermissionOption] {
    options.filter_map(option => {
      guard string_field(option, "kind") == Some(kind) &&
        string_field(option, "optionId") is Some(id) else {
        return None
      }
      Some({ id, name: string_field(option, "name").unwrap_or(id), })
    })
  }

  Some({
    tool,
    allow_once: if offered("allow_once") is [option] {
      Some(option)
    } else {
      None
    },
    reject_once: offered("reject_once").get(0),
  })
}
