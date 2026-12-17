///|
/// UTF-8 byte budget for one rendered tool description (including a trailing
/// newline from `println`), safely below `mbtx`'s 48,000-byte / char output
/// limits even for CJK and emoji-heavy schemas.
const MaxDescribeTextBytes : Int32 = 36_000

///|
/// Maximum UTF-8 bytes allocated to server instructions inside `describe`.
const MaxDescribeInstructionsBytes : Int32 = 4_000

///|
/// Maximum UTF-8 bytes allocated to a tool's description inside `describe`.
const MaxDescribeDescriptionBytes : Int32 = 6_000

///|
/// Maximum characters shown for one property or definition key in a schema
/// outline.
const MaxOutlineKeyChars : Int32 = 80

///|
/// Maximum characters shown for one property's first-line description in a
/// schema outline.
const MaxOutlineDescChars : Int32 = 120

///|
/// UTF-8 byte length of `text`.
fn utf8_bytes(text : String) -> Int32 {
  @utf8.encode(text).length()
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
/// Prefix of `text` fitting within `max_bytes` UTF-8 bytes on whole-character
/// boundaries, returning `(kept, truncated)`.
fn truncate_utf8(text : String, max_bytes : Int32) -> (String, Bool) {
  if max_bytes <= 0 {
    return ("", !text.is_empty())
  }
  if utf8_bytes(text) <= max_bytes {
    return (text, false)
  }
  let kept = StringBuilder()
  let mut used = 0
  for ch in text {
    let size = char_utf8_bytes(ch)
    if used + size > max_bytes {
      return (kept.to_string(), true)
    }
    kept.write_char(ch)
    used += size
  }
  (kept.to_string(), false)
}

///|
/// Clamp `text` to at most `max_bytes` UTF-8 bytes, appending `…` (3 UTF-8
/// bytes) when truncated.
fn cap_utf8(text : String, max_bytes : Int32) -> (String, Bool) {
  if max_bytes <= 0 {
    return ("", !text.is_empty())
  }
  if utf8_bytes(text) <= max_bytes {
    return (text, false)
  }
  if max_bytes < 3 {
    return truncate_utf8(text, max_bytes)
  }
  let (prefix, _) = truncate_utf8(text, max_bytes - 3)
  ("\{prefix}…", true)
}

///|
/// Render one tool's detailed description and arguments schema for the model
/// within `MaxDescribeTextBytes` UTF-8 bytes (leaving 1 byte for `println`'s
/// trailing newline). When the full serialized `input_schema` exceeds the
/// remaining byte budget, an incrementally budgeted structural outline is
/// rendered instead while the caller retains the complete raw `Json`.
pub fn render_describe(
  server~ : String,
  name~ : String,
  description~ : String,
  instructions? : String,
  input_schema~ : Json,
) -> String {
  let header = "## \{server} / \{name}"
  let footer = "\n\nCall with `@mcp.call(\{Json(server).stringify()}, \{Json(name).stringify()}, arguments)` -> `CallResult { content : String, is_error : Bool, data : Json?, images : Array[String] }`. Check `result.is_error`; read `result.content` for text, or inspect `result.data` when the server returns structured output."
  let fixed_bytes = utf8_bytes(header) + utf8_bytes(footer) + 1
  let mut remaining = if MaxDescribeTextBytes > fixed_bytes {
    MaxDescribeTextBytes - fixed_bytes
  } else {
    0
  }
  let out = StringBuilder()
  out.write_string(header)
  // 1. Optional server instructions (clearly attributed as server guidance).
  if instructions is Some(raw_instructions) {
    let trimmed = raw_instructions.trim().to_owned()
    if !trimmed.is_empty() {
      let prefix = "\n\nInstructions from `\{server}` (server-provided guidance):\n"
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
        let (shown, _) = cap_utf8(trimmed, allowed)
        let block = prefix + shown
        out.write_string(block)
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
        out.write_string(block)
        remaining -= utf8_bytes(block)
      } else if allowed > note_bytes + 3 {
        let (shown, _) = cap_utf8(trimmed_desc, allowed - note_bytes)
        let block = "\n\{shown}\{note}"
        out.write_string(block)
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
    out.write_string(schema_label)
    out.write_string(raw_schema)
  } else {
    let outline = render_schema_outline(
      input_schema,
      raw_schema_bytes~,
      budget=remaining,
    )
    out.write_string(outline)
  }
  out.write_string(footer)
  out.to_string()
}

///|
/// Incrementally byte-budgeted structural outline for an oversized JSON Schema.
/// Guarantees its UTF-8 byte length stays within `budget` (when `budget` can
/// hold the mandatory omission notice).
fn render_schema_outline(
  schema : Json,
  raw_schema_bytes~ : Int32,
  budget~ : Int32,
) -> String {
  let heading = "\n\nArguments schema (outline):"
  let closing_note = "\n[full input_schema is \{raw_schema_bytes} UTF-8 bytes; inspect or filter `info.input_schema` directly in your script]"
  let heading_bytes = utf8_bytes(heading)
  let note_bytes = utf8_bytes(closing_note)
  if budget <= note_bytes {
    let (short_note, _) = cap_utf8(closing_note, budget)
    return short_note
  }
  if budget < heading_bytes + note_bytes {
    return closing_note
  }
  let body = StringBuilder()
  let mut left = budget - heading_bytes - note_bytes
  fn try_append(line : String) -> Bool {
    let size = utf8_bytes(line)
    if size <= left {
      body.write_string(line)
      left -= size
      true
    } else {
      false
    }
  }

  match schema {
    True => ignore(try_append("\n- allows any value (true)"))
    False => ignore(try_append("\n- rejects all values (false)"))
    Object(fields) => {
      if fields.get("$ref") is Some(String(target)) {
        ignore(try_append("\n- $ref: \{one_line(target, MaxOutlineKeyChars)}"))
      }
      let top_type = schema_type_label(schema)
      if !top_type.is_empty() {
        ignore(try_append("\n- type: \{top_type}"))
      }
      // Required fields (incrementally budgeted).
      if fields.get("required") is Some(Array(req)) && !req.is_empty() {
        let req_names : Array[String] = []
        for item in req {
          if item is String(name) {
            req_names.push(one_line(name, MaxOutlineKeyChars))
          }
        }
        if !req_names.is_empty() {
          append_bounded_list(
            "\n- required: ",
            req_names,
            body,
            left_ref => left = left_ref,
            left,
          )
        }
      }
      // Top-level properties (incrementally budgeted with omission count).
      if fields.get("properties") is Some(Object(props)) && !props.is_empty() {
        let total = props.length()
        if try_append("\n- properties (\{total}):") {
          let mut shown = 0
          let mut idx = 0
          for key, prop_schema in props {
            let remaining_after = total - idx - 1
            let omission_reserve = if remaining_after > 0 {
              utf8_bytes("\n  ... (+\{total} more properties omitted)")
            } else {
              0
            }
            let line = format_property_line(key, prop_schema)
            let line_bytes = utf8_bytes(line)
            if line_bytes + omission_reserve <= left {
              body.write_string(line)
              left -= line_bytes
              shown += 1
              idx += 1
            } else {
              let omitted = total - shown
              ignore(
                try_append("\n  ... (+\{omitted} more properties omitted)"),
              )
              break
            }
          }
        }
      }
      // Combinators (`oneOf`, `anyOf`, `allOf`).
      for keyword in ["oneOf", "anyOf", "allOf"] {
        if fields.get(keyword) is Some(Array(branches)) && !branches.is_empty() {
          let summaries : Array[String] = []
          for branch in branches {
            summaries.push(branch_summary(branch))
          }
          append_bounded_list(
            "\n- \{keyword} (\{branches.length()}): ",
            summaries,
            body,
            left_ref => left = left_ref,
            left,
          )
        }
      }
      // Array item schema (`items`, `prefixItems`).
      match fields.get("items") {
        Some(Array(tuple_items)) if !tuple_items.is_empty() =>
          ignore(try_append("\n- items (tuple of \{tuple_items.length()})"))
        Some(item_schema) =>
          ignore(try_append("\n- items: \{branch_summary(item_schema)}"))
        None => ()
      }
      if fields.get("prefixItems") is Some(Array(prefix_items)) &&
        !prefix_items.is_empty() {
        ignore(try_append("\n- prefixItems: \{prefix_items.length()} item(s)"))
      }
      // `$defs` / `definitions` keys (incrementally budgeted).
      for def_key in ["$defs", "definitions"] {
        if fields.get(def_key) is Some(Object(defs)) && !defs.is_empty() {
          let names : Array[String] = []
          for name, _ in defs {
            names.push(one_line(name, MaxOutlineKeyChars))
          }
          append_bounded_list(
            "\n- \{def_key} (\{names.length()}): ",
            names,
            body,
            left_ref => left = left_ref,
            left,
          )
        }
      }
    }
    _ => ()
  }
  heading + body.to_string() + closing_note
}

///|
/// Format one property entry line for the schema outline.
fn format_property_line(key : String, prop_schema : Json) -> String {
  let shown_key = one_line(key, MaxOutlineKeyChars)
  let kind = branch_summary(prop_schema)
  let size = utf8_bytes(prop_schema.stringify())
  let desc = match prop_schema {
    { "description": String(d), .. } => one_line(d, MaxOutlineDescChars)
    _ => ""
  }
  if desc.is_empty() {
    "\n  - \{shown_key} (\{kind}, \{size}B)"
  } else {
    "\n  - \{shown_key} (\{kind}, \{size}B): \{desc}"
  }
}

///|
/// Short label for a schema or combinator branch.
fn branch_summary(schema : Json) -> String {
  match schema {
    True => "any"
    False => "never"
    { "$ref": String(target), .. } => "$ref \{one_line(target, 48)}"
    Object(fields) => {
      let kind = schema_type_label(schema)
      let label = if !kind.is_empty() {
        kind
      } else if fields.contains("oneOf") {
        "oneOf"
      } else if fields.contains("anyOf") {
        "anyOf"
      } else if fields.contains("allOf") {
        "allOf"
      } else if fields.contains("enum") {
        "enum"
      } else if fields.contains("const") {
        "const"
      } else if fields.contains("properties") {
        "object"
      } else {
        "schema"
      }
      match fields.get("title") {
        Some(String(title)) if !title.is_blank() =>
          "\{label} (\{one_line(title, 40)})"
        _ => label
      }
    }
    _ => "schema"
  }
}

///|
/// The JSON Schema `type` value as a concise string, or "" when absent.
fn schema_type_label(schema : Json) -> String {
  match schema {
    { "type": String(t), .. } => one_line(t, 32)
    { "type": Array(types), .. } => {
      let names : Array[String] = []
      for item in types {
        if item is String(t) {
          names.push(one_line(t, 24))
        }
      }
      names.join("|")
    }
    _ => ""
  }
}

///|
/// Append a comma-separated list under `prefix` within `left` UTF-8 bytes,
/// noting how many trailing entries were omitted if the budget ran out.
fn append_bounded_list(
  prefix : String,
  items : Array[String],
  out : StringBuilder,
  set_left : (Int32) -> Unit,
  initial_left : Int32,
) -> Unit {
  let prefix_bytes = utf8_bytes(prefix)
  let total = items.length()
  let max_tail = utf8_bytes(", ... (+\{total} more)")
  if initial_left < prefix_bytes + max_tail {
    return
  }
  out.write_string(prefix)
  let mut left = initial_left - prefix_bytes
  let mut shown = 0
  for index, item in items {
    let sep = if shown == 0 { "" } else { ", " }
    let remaining_after = total - index - 1
    let reserve = if remaining_after > 0 {
      utf8_bytes(", ... (+\{remaining_after} more)")
    } else {
      0
    }
    let piece = sep + item
    let piece_bytes = utf8_bytes(piece)
    if piece_bytes + reserve <= left {
      out.write_string(piece)
      left -= piece_bytes
      shown += 1
    } else {
      let omitted = total - shown
      let tail = if shown == 0 {
        "... (+\{omitted} omitted)"
      } else {
        ", ... (+\{omitted} more)"
      }
      let tail_bytes = utf8_bytes(tail)
      if tail_bytes <= left {
        out.write_string(tail)
        left -= tail_bytes
      }
      break
    }
  }
  set_left(left)
}
