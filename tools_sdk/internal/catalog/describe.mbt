///|
/// UTF-8 byte budget for one rendered tool description (including a trailing
/// newline from `println`), safely below `mbtx`'s 48,000-byte / char output
/// limits even for CJK and emoji-heavy schemas.
const MaxDescribeTextBytes : Int32 = 36_000

///|
/// Maximum UTF-8 bytes shown for a server or tool identifier in rendered
/// description text (`ToolDescription.server` / `.name` retain raw values).
const MaxDescribeIdBytes : Int32 = 256

///|
/// Maximum UTF-8 bytes allocated to server instructions inside `describe`.
const MaxDescribeInstructionsBytes : Int32 = 4_000

///|
/// Maximum UTF-8 bytes allocated to a tool's description inside `describe`.
const MaxDescribeDescriptionBytes : Int32 = 6_000

///|
/// Maximum UTF-8 bytes kept for a single string leaf inside a pruned schema
/// preview before appending `...`.
const MaxSchemaLeafStringBytes : Int32 = 120

///|
/// Containers whose full compact JSON fits within this many UTF-8 bytes are
/// kept inline as atomic leaves instead of collapsing to a placeholder.
const MaxInlineSchemaNodeBytes : Int32 = 48

///|
/// UTF-8 byte length of `text` without allocating an encoded buffer.
fn utf8_bytes(text : String) -> Int32 {
  let mut total = 0
  for ch in text {
    total += char_utf8_bytes(ch)
  }
  total
}

///|
/// UTF-8 byte length of a single Unicode scalar value.
fn char_utf8_bytes(ch : Char) -> Int32 {
  let cp = ch.to_int()
  if cp <= 0x7F {
    1
  } else if cp <= 0x7FF {
    2
  } else if cp <= 0xFFFF {
    3
  } else {
    4
  }
}

///|
/// Return the longest prefix of `text` fitting within `max_bytes` UTF-8 bytes
/// on whole-character boundaries. Single-pass, no intermediate buffer when
/// `text` already fits.
fn cap_utf8(text : String, max_bytes : Int32) -> String {
  if max_bytes <= 0 {
    return ""
  }
  // Each UTF-16 code unit encodes to at most 3 UTF-8 bytes (a surrogate pair
  // is 2 code units -> 4 UTF-8 bytes), so short strings fit in O(1).
  if text.length() <= max_bytes / 3 {
    return text
  }
  let mut bytes = 0
  let mut utf16 = 0
  for ch in text {
    let size = char_utf8_bytes(ch)
    if bytes + size > max_bytes {
      return text[:utf16].to_owned()
    }
    bytes += size
    utf16 += ch.utf16_len()
  }
  text
}

///|
/// Render one tool's detailed description and arguments schema for the model
/// within `MaxDescribeTextBytes` UTF-8 bytes (leaving 1 byte for `println`'s
/// trailing newline). Displayed identifiers are bounded while the caller
/// retains exact `server`, `name`, and `input_schema`. When the full
/// serialized `input_schema` exceeds the remaining byte budget, a
/// breadth-first byte-budgeted JSON preview is rendered instead.
pub fn render_describe(
  server~ : String,
  name~ : String,
  description~ : String,
  instructions? : String,
  input_schema~ : Json,
) -> String {
  let shown_server = cap_utf8(server, MaxDescribeIdBytes)
  let shown_name = cap_utf8(name, MaxDescribeIdBytes)
  let header = "## \{shown_server} / \{shown_name}"
  let call_expr = if shown_server != server || shown_name != name {
    "`@mcp.call(info.server, info.name, arguments)`"
  } else {
    "`@mcp.call(\{server.escape()}, \{name.escape()}, arguments)`"
  }
  let footer = "\n\nCall with \{call_expr} -> `CallResult { content : String, is_error : Bool, data : Json?, images : Array[String] }`. Check `result.is_error`; read `result.content` for text, or inspect `result.data` when the server returns structured output."
  let fixed_bytes = utf8_bytes(header) + utf8_bytes(footer) + 1
  let mut remaining = if MaxDescribeTextBytes > fixed_bytes {
    MaxDescribeTextBytes - fixed_bytes
  } else {
    0
  }
  let out = StringBuilder()
  out <+ "\{header}"
  // 1. Optional server instructions (clearly attributed as server guidance).
  if instructions is Some(raw_instructions) {
    let trimmed = raw_instructions.trim().to_owned()
    if !trimmed.is_empty() {
      let prefix = "\n\nInstructions from `\{shown_server}` (server-provided guidance):\n"
      let prefix_bytes = utf8_bytes(prefix)
      let reserve_for_rest = 512
      let allowed = if remaining > prefix_bytes + reserve_for_rest {
        (remaining - prefix_bytes - reserve_for_rest).min(
          MaxDescribeInstructionsBytes,
        )
      } else {
        0
      }
      if allowed > 0 {
        let block = prefix + cap_utf8(trimmed, allowed)
        out <+ "\{block}"
        remaining -= utf8_bytes(block)
      }
    }
  }
  // 2. Tool description (bounded so a huge description cannot starve the schema).
  let trimmed_desc = description.trim().to_owned()
  if !trimmed_desc.is_empty() {
    let note = "\n[description truncated; read full text from `info.description`]"
    let note_bytes = utf8_bytes(note)
    let reserve_for_schema = 512
    let allowed = if remaining > 1 + reserve_for_schema {
      (remaining - 1 - reserve_for_schema).min(MaxDescribeDescriptionBytes)
    } else {
      0
    }
    if allowed > 0 {
      if utf8_bytes(trimmed_desc) <= allowed {
        let block = "\n\{trimmed_desc}"
        out <+ "\{block}"
        remaining -= utf8_bytes(block)
      } else if allowed > note_bytes + 3 {
        let block = "\n\{cap_utf8(trimmed_desc, allowed - note_bytes)}\{note}"
        out <+ "\{block}"
        remaining -= utf8_bytes(block)
      }
    }
  }
  // 3. Arguments schema: full JSON when it fits, else budgeted structural outline.
  let schema_label = "\n\nArguments schema: "
  let raw_schema = input_schema.stringify()
  let raw_schema_bytes = utf8_bytes(raw_schema)
  let full_schema_bytes = utf8_bytes(schema_label) + raw_schema_bytes
  if full_schema_bytes <= remaining {
    out <+ "\{schema_label}\{raw_schema}"
  } else {
    let outline = render_schema_outline(
      input_schema,
      raw_schema_bytes~,
      budget=remaining,
    )
    out <+ "\{outline}"
  }
  out <+ "\{footer}"
  out.to_string()
}

///|
priv struct PrunedChild {
  key_json : String?
  node : PrunedNode
}

///|
priv enum PrunedKind {
  Leaf
  Container(
    is_object~ : Bool,
    source~ : Json,
    total~ : Int32,
    children~ : Array[PrunedChild],
  )
}

///|
priv struct PrunedNode {
  kind : PrunedKind
  initial_json : String
  initial_bytes : Int32
}

///|
/// Incrementally byte-budgeted breadth-first preview for an oversized JSON
/// Schema. Guarantees its UTF-8 byte length stays within `budget`.
fn render_schema_outline(
  schema : Json,
  raw_schema_bytes~ : Int32,
  budget~ : Int32,
) -> String {
  let heading = "\n\nArguments schema (outline):\n"
  let closing_note = "\n[full input_schema is \{raw_schema_bytes} UTF-8 bytes; inspect or filter `info.input_schema` directly in your script]"
  let heading_bytes = utf8_bytes(heading)
  let note_bytes = utf8_bytes(closing_note)
  if budget <= note_bytes {
    return cap_utf8(closing_note, budget)
  }
  if budget < heading_bytes + note_bytes {
    return closing_note
  }
  let preview = prune_json_bfs(
    schema,
    budget=budget - heading_bytes - note_bytes,
  )
  "\{heading}\{preview}\{closing_note}"
}

///|
/// Return the compact UTF-8 byte length of `value` if it fits within `limit`,
/// aborting immediately once the limit is exceeded so huge subtrees stay O(1).
fn inline_json_bytes(value : Json, limit : Int32) -> Int32? {
  if limit <= 0 {
    return None
  }
  match value {
    Object(fields) => {
      if fields.length() > limit / 4 {
        return None
      }
      let mut used = 2
      let mut first = true
      for key, item in fields {
        let overhead = (if first { 0 } else { 1 }) +
          utf8_bytes(Json::string(key).stringify()) +
          1
        guard inline_json_bytes(item, limit - used - overhead) is Some(item_b) else {
          return None
        }
        used += overhead + item_b
        first = false
      }
      if used <= limit {
        Some(used)
      } else {
        None
      }
    }
    Array(items) => {
      if items.length() > limit / 2 {
        return None
      }
      let mut used = 2
      for index, item in items {
        let overhead = if index == 0 { 0 } else { 1 }
        guard inline_json_bytes(item, limit - used - overhead) is Some(item_b) else {
          return None
        }
        used += overhead + item_b
      }
      if used <= limit {
        Some(used)
      } else {
        None
      }
    }
    _ => {
      let bytes = utf8_bytes(value.stringify())
      if bytes <= limit {
        Some(bytes)
      } else {
        None
      }
    }
  }
}

///|
fn PrunedNode::from_json(value : Json) -> PrunedNode {
  if inline_json_bytes(value, MaxInlineSchemaNodeBytes) is Some(bytes) {
    return {
      kind: Leaf,
      initial_json: value.stringify(),
      initial_bytes: bytes,
    }
  }
  match value {
    Object(fields) => {
      let placeholder = Json::string("...(\{fields.length()} keys)").stringify()
      {
        kind: Container(is_object=true, source=value, total=fields.length(), children=[]),
        initial_json: placeholder,
        initial_bytes: utf8_bytes(placeholder),
      }
    }
    Array(items) => {
      let placeholder = Json::string("...(\{items.length()} items)").stringify()
      {
        kind: Container(is_object=false, source=value, total=items.length(), children=[]),
        initial_json: placeholder,
        initial_bytes: utf8_bytes(placeholder),
      }
    }
    String(text) => {
      let capped = if utf8_bytes(text) > MaxSchemaLeafStringBytes {
        "\{cap_utf8(text, MaxSchemaLeafStringBytes)}..."
      } else {
        text
      }
      let encoded = Json::string(capped).stringify()
      { kind: Leaf, initial_json: encoded, initial_bytes: utf8_bytes(encoded), }
    }
    _ => {
      let encoded = value.stringify()
      { kind: Leaf, initial_json: encoded, initial_bytes: utf8_bytes(encoded), }
    }
  }
}

///|
fn omitted_tail(is_object~ : Bool, omitted : Int32) -> String {
  if omitted <= 0 {
    ""
  } else if is_object {
    ",\"...\":\"+\{omitted} more\""
  } else {
    ",\"...+\{omitted} more\""
  }
}

///|
fn PrunedNode::is_collapsed(self : PrunedNode) -> Bool {
  match self.kind {
    Leaf => false
    Container(children~, ..) => children.is_empty()
  }
}

///|
/// Collapse back any expanded array whose shown elements are all still
/// collapsed placeholders, avoiding low-information placeholder-only lists.
fn PrunedNode::prune_empty_array_shells(self : PrunedNode) -> Unit {
  guard self.kind is Container(is_object~, children~, ..) &&
    !children.is_empty() else {
    return
  }
  let mut all_collapsed = true
  for child in children {
    child.node.prune_empty_array_shells()
    if !child.node.is_collapsed() {
      all_collapsed = false
    }
  }
  if !is_object && all_collapsed {
    children.clear()
  }
}

///|
fn PrunedNode::write_to(self : PrunedNode, out : StringBuilder) -> Unit {
  guard self.kind is Container(is_object~, total~, children~, ..) &&
    !children.is_empty() else {
    out <+ "\{self.initial_json}"
    return
  }
  let open = if is_object { "{" } else { "[" }
  out <+ "\{open}"
  for index, child in children {
    if index > 0 {
      out <+ ","
    }
    if child.key_json is Some(key_json) {
      out <+ "\{key_json}:"
    }
    child.node.write_to(out)
  }
  let tail = omitted_tail(is_object~, total - children.length())
  let close = if is_object { "}" } else { "]" }
  out <+ "\{tail}\{close}"
}

///|
/// Expand `value` top-down in FIFO breadth-first order until adding the next
/// child would exceed `budget` UTF-8 bytes.
fn prune_json_bfs(value : Json, budget~ : Int32) -> String {
  let root = PrunedNode::from_json(value)
  if root.initial_bytes > budget {
    return cap_utf8(root.initial_json, budget)
  }
  let mut used = root.initial_bytes
  let queue : Array[PrunedNode] = [root]
  let mut head = 0
  while head < queue.length() {
    let node = queue[head]
    head += 1
    guard node.kind is Container(is_object~, source~, total~, children~) else {
      continue
    }
    fn try_push(key_json : String?, item : Json) -> Bool {
      let child = PrunedNode::from_json(item)
      let shown = children.length()
      let key_bytes = match key_json {
        Some(k) => utf8_bytes(k) + 1
        None => 0
      }
      let entry_bytes = key_bytes + child.initial_bytes
      let new_tail = utf8_bytes(omitted_tail(is_object~, total - shown - 1))
      let delta = if shown == 0 {
        2 + entry_bytes + new_tail - node.initial_bytes
      } else {
        let old_tail = utf8_bytes(omitted_tail(is_object~, total - shown))
        1 + entry_bytes + new_tail - old_tail
      }
      if used + delta <= budget {
        used += delta
        children.push({ key_json, node: child, })
        if child.kind is Container(..) {
          queue.push(child)
        }
        true
      } else {
        false
      }
    }

    match source {
      Object(fields) =>
        for key, item in fields {
          if !try_push(Some(Json::string(key).stringify()), item) {
            break
          }
        }
      Array(items) =>
        for item in items {
          if !try_push(None, item) {
            break
          }
        }
      _ => ()
    }
  }
  root.prune_empty_array_shells()
  let out = StringBuilder()
  root.write_to(out)
  out.to_string()
}
