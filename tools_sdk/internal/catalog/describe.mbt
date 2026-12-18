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
/// serialized `input_schema` exceeds the remaining byte budget, a UTF-8 capped
/// prefix and pointer to `info.input_schema` are rendered instead.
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
  // 3. Arguments schema: full JSON when it fits, else UTF-8 capped prefix.
  let schema_label = "\n\nArguments schema: "
  let raw_schema = input_schema.stringify()
  let raw_schema_bytes = utf8_bytes(raw_schema)
  let label_bytes = utf8_bytes(schema_label)
  if label_bytes + raw_schema_bytes <= remaining {
    out <+ "\{schema_label}\{raw_schema}"
  } else {
    let note = "\n[input_schema truncated (\{raw_schema_bytes} UTF-8 bytes total); inspect or filter `info.input_schema` directly in your script]"
    let note_bytes = utf8_bytes(note)
    if remaining <= note_bytes {
      let capped_note = cap_utf8(note, remaining)
      out <+ "\{capped_note}"
    } else if remaining <= label_bytes + note_bytes {
      out <+ "\{note}"
    } else {
      let prefix = cap_utf8(raw_schema, remaining - label_bytes - note_bytes)
      out <+ "\{schema_label}\{prefix}\{note}"
    }
  }
  out <+ "\{footer}"
  out.to_string()
}
