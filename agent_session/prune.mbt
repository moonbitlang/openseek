///|
/// Minimum tool-result character length before the fast-path pruner trims it.
pub const PruneToolResultThresholdChars : Int32 = 8_192

///|
/// Head character budget preserved when pruning an oversized tool result.
pub const PruneHeadChars : Int32 = 4_096

///|
/// Tail character budget preserved when pruning an oversized tool result.
pub const PruneTailChars : Int32 = 1_024

///|
/// One oversized `Tool` event marked for bounded head + marker + tail
/// projection.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct PruneEntry {
  sequence : Int32
  head_chars : Int32
  tail_chars : Int32
  source : String?
}

///|
/// Append-only metadata recording tool-result entries pruned from model-facing
/// projection without mutating raw `.jsonl` events.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct SessionPrune {
  entries : Array[PruneEntry]
}

///|
/// Render an oversized tool-result string as bounded head + explicit re-read
/// marker + tail.
pub fn prune_tool_result_text(
  raw : String,
  head_chars~ : Int32 = PruneHeadChars,
  tail_chars~ : Int32 = PruneTailChars,
  source? : String,
) -> String {
  let total = raw.char_length()
  let keep_head = if head_chars < 0 { 0 } else { head_chars }
  let keep_tail = if tail_chars < 0 { 0 } else { tail_chars }
  if total <= keep_head + keep_tail {
    return raw
  }
  let head = String::from_iter(raw.iter().take(keep_head))
  let tail = String::from_iter(raw.iter().drop(total - keep_tail))
  let omitted = total - keep_head - keep_tail
  let from_part = match source {
    Some(label) if !label.is_blank() => " from \{label}"
    _ => ""
  }
  "\{head}\n[truncated \{omitted} chars\{from_part}; re-read needed lines/pages before relying on omitted parts]\n\{tail}"
}

///|
fn tool_source_label(call : @deepseek.ToolCall) -> String {
  let parsed = @json.parse(call.arguments) catch { _ => Json::null() }
  let path_hint = match parsed {
    { "path": String(path), .. } if !path.is_blank() => Some(path)
    { "filename": String(path), .. } if !path.is_blank() => Some(path)
    { "file": String(path), .. } if !path.is_blank() => Some(path)
    _ => None
  }
  match path_hint {
    Some(path) => "\{call.name}(\{path})"
    None => call.name
  }
}

///|
fn content_char_length(content : Content) -> Int32 {
  let mut total : Int32 = 0
  for part in content.0 {
    match part {
      Text(text) => total += text.char_length()
      Image(_) => total += 256
    }
  }
  total
}

///|
/// Conservative token estimate for mixed ASCII / CJK text: ~3 ASCII chars per
/// token and ~1.5 tokens per non-ASCII character (rounded up), avoiding the
/// 3-4x overcounting of treating ASCII chars 1:1 as tokens.
pub fn estimate_text_tokens(text : String) -> Int64 {
  let mut ascii : Int64 = 0
  let mut non_ascii : Int64 = 0
  for ch in text {
    if ch.to_int() < 128 {
      ascii += 1L
    } else {
      non_ascii += 1L
    }
  }
  (ascii + 2L) / 3L + (non_ascii * 3L + 1L) / 2L
}

///|
fn content_token_estimate(content : Content) -> Int64 {
  let mut total : Int64 = 0
  for part in content.0 {
    match part {
      Text(text) => total += estimate_text_tokens(text)
      Image(_) => total += 256L
    }
  }
  total
}

///|
/// Collect prunable oversized `Tool` entries up to `up_to_sequence` (inclusive),
/// skipping events already covered by a surviving `Summary` or already listed
/// in `existing`.
pub fn collect_prunable_entries(
  session : Session,
  up_to_sequence~ : Int32,
  existing~ : Map[Int32, PruneEntry] = Map([]),
  threshold_chars~ : Int32 = PruneToolResultThresholdChars,
  head_chars~ : Int32 = PruneHeadChars,
  tail_chars~ : Int32 = PruneTailChars,
) -> Array[PruneEntry] {
  let events = session.events()
  let call_sources : Map[String, String] = Map([])
  let entries : Array[PruneEntry] = []
  for event in events {
    let seq = event.sequence()
    if seq > up_to_sequence {
      break
    }
    if is_covered_by_later_summary(event, events) {
      continue
    }
    match event.item() {
      Assistant(msg) =>
        for call in msg.tool_calls() {
          call_sources[call.id] = tool_source_label(call)
        }
      Tool(result) =>
        if !existing.contains(seq) &&
          content_char_length(result.content()) > threshold_chars {
          entries.push({
            sequence: seq,
            head_chars,
            tail_chars,
            source: call_sources.get(result.tool_call_id()),
          })
        }
      _ => ()
    }
  }
  entries
}

///|
/// Build a validated `Prune` item referencing existing events in this session.
pub fn Session::prune_item(
  self : Session,
  entries : Array[PruneEntry],
) -> SessionItem raise {
  if entries.is_empty() {
    fail("prune requires at least one entry")
  }
  for entry in entries {
    if entry.sequence <= 0 || entry.sequence > self.last_sequence {
      fail(
        "prune entry sequence \{entry.sequence} out of range 1..\{self.last_sequence}",
      )
    }
  }
  Prune({ entries, })
}

///|
/// Append non-destructive tool-result pruning metadata to the session.
pub fn Session::prune(
  self : Session,
  entries : Array[PruneEntry],
  unix_ms~ : Int64 = 0,
) -> Session raise {
  self.append(self.prune_item(entries), unix_ms~)
}
