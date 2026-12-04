///|
/// Boundary byte length saved at the head and tail of committed JSONL bytes so
/// callers can verify a file was only appended to before reading just its tail.
pub const IncrementalAnchorBytes : Int32 = 48

///|
/// Persistent incremental state covering `[0, committed_bytes)` of an
/// append-only session JSONL log, always aligned to a `\n` boundary.
pub struct IncrementalLog {
  committed_bytes : Int64
  committed_lines : Int32
  committed_has_content : Bool
  header : SessionFileHeader?
  events : Array[@agent_session.SessionEvent]
  errors : Array[LineError]
  head_anchor : Bytes
  tail_anchor : Bytes
}

///|
/// Empty incremental state at offset `0`.
pub fn IncrementalLog::new() -> IncrementalLog {
  {
    committed_bytes: 0L,
    committed_lines: 0,
    committed_has_content: false,
    header: None,
    events: [],
    errors: [],
    head_anchor: b"",
    tail_anchor: b"",
  }
}

///|
/// Number of durable `\n`-terminated bytes parsed into this state.
pub fn IncrementalLog::committed_bytes(self : IncrementalLog) -> Int64 {
  self.committed_bytes
}

///|
/// Leading file bytes (up to `IncrementalAnchorBytes`) used to verify the head
/// of the log was not rewritten.
pub fn IncrementalLog::head_anchor(self : IncrementalLog) -> Bytes {
  self.head_anchor
}

///|
/// Trailing bytes ending at `committed_bytes` (up to `IncrementalAnchorBytes`)
/// used to verify an append-only continuation.
pub fn IncrementalLog::tail_anchor(self : IncrementalLog) -> Bytes {
  self.tail_anchor
}

///|
fn last_newline_index(bytes : BytesView) -> Int32? {
  let mut i = bytes.length()
  while i > 0 {
    i -= 1
    if bytes[i] == b'\n' {
      return Some(i)
    }
  }
  None
}

///|
fn append_head_anchor(existing : Bytes, added : BytesView) -> Bytes {
  if existing.length() >= IncrementalAnchorBytes {
    return existing
  }
  let need = IncrementalAnchorBytes - existing.length()
  let take = if added.length() < need { added.length() } else { need }
  let buf = Buffer()
  buf.write_bytesview(existing)
  buf.write_bytesview(added[:take])
  buf.to_bytes()
}

///|
fn update_tail_anchor(existing : Bytes, added : BytesView) -> Bytes {
  if added.length() >= IncrementalAnchorBytes {
    return added[added.length() - IncrementalAnchorBytes:].to_owned()
  }
  let combined_len = existing.length() + added.length()
  let buf = Buffer()
  if combined_len <= IncrementalAnchorBytes {
    buf.write_bytesview(existing)
    buf.write_bytesview(added)
  } else {
    let keep_from_existing = IncrementalAnchorBytes - added.length()
    buf.write_bytesview(existing[existing.length() - keep_from_existing:])
    buf.write_bytesview(added)
  }
  buf.to_bytes()
}

///|
/// Advance `self` with raw bytes read starting at `self.committed_bytes`.
///
/// Any `\n`-terminated prefix of `chunk` advances `committed_bytes` and appends
/// newly decoded events to the durable prefix state. A trailing unterminated
/// fragment is decoded transiently with torn-tail tolerance and excluded from
/// `committed_bytes` so the next poll re-reads that line once completed.
///
/// Returns `(next_state, full_parsed_log, fresh_events)`.
pub fn IncrementalLog::advance(
  self : IncrementalLog,
  chunk : Bytes,
) -> (IncrementalLog, ParsedLog, Array[@agent_session.SessionEvent]) {
  self.advance_impl(chunk, true)
}

///|
/// Same incremental parse as `advance`, consuming `self` without copying the
/// accumulated committed event array on each poll (`O(delta)` per poll).
pub fn IncrementalLog::advance_owned(
  self : IncrementalLog,
  chunk : Bytes,
) -> (IncrementalLog, ParsedLog, Array[@agent_session.SessionEvent]) {
  self.advance_impl(chunk, false)
}

///|
fn IncrementalLog::advance_impl(
  self : IncrementalLog,
  chunk : Bytes,
  copy_buffers : Bool,
) -> (IncrementalLog, ParsedLog, Array[@agent_session.SessionEvent]) {
  if chunk.is_empty() {
    let parsed : ParsedLog = {
      header: self.header,
      events: self.events,
      errors: self.errors,
      partial_tail: false,
    }
    return (self, parsed, [])
  }
  let view = chunk[:]
  let fresh_events : Array[@agent_session.SessionEvent] = []
  let (next_state, tail_view) = match last_newline_index(view) {
    Some(nl_idx) => {
      let committed_len = nl_idx + 1
      let committed_slice = view[:committed_len]
      let raw_text = @utf8.decode_lossy(committed_slice)
      // Drop the single guaranteed trailing `\n` before splitting so the number
      // of elements equals the count of `\n`-terminated lines consumed.
      let line_text = if raw_text.has_suffix("\n") {
        raw_text[:raw_text.length() - 1].to_owned()
      } else {
        raw_text
      }
      let lines : Array[String] = line_text
        .split("\n")
        .map(line => line.to_owned())
        .collect()
      let committed_events = if copy_buffers {
        self.events.copy()
      } else {
        self.events
      }
      let committed_errors = if copy_buffers {
        self.errors.copy()
      } else {
        self.errors
      }
      let prev_len = committed_events.length()
      let (header, first_content_after, _) = parse_lines_into(
        lines,
        self.committed_lines,
        true,
        !self.committed_has_content,
        self.header,
        committed_events,
        committed_errors,
      )
      for i in prev_len..<committed_events.length() {
        fresh_events.push(committed_events[i])
      }
      let next_state : IncrementalLog = {
        committed_bytes: self.committed_bytes + committed_len.to_int64(),
        committed_lines: self.committed_lines + lines.length(),
        committed_has_content: !first_content_after,
        header,
        events: committed_events,
        errors: committed_errors,
        head_anchor: append_head_anchor(self.head_anchor, committed_slice),
        tail_anchor: update_tail_anchor(self.tail_anchor, committed_slice),
      }
      (next_state, view[committed_len:])
    }
    None => (self, view)
  }
  if tail_view.is_empty() {
    let parsed : ParsedLog = {
      header: next_state.header,
      events: next_state.events,
      errors: next_state.errors,
      partial_tail: false,
    }
    return (next_state, parsed, fresh_events)
  }
  let tail_events = next_state.events.copy()
  let tail_errors = next_state.errors.copy()
  let tail_text = @utf8.decode_lossy(tail_view)
  let prev_tail_len = tail_events.length()
  let (tail_header, _, partial_tail) = parse_lines_into(
    [tail_text],
    next_state.committed_lines,
    false,
    !next_state.committed_has_content,
    next_state.header,
    tail_events,
    tail_errors,
  )
  for i in prev_tail_len..<tail_events.length() {
    fresh_events.push(tail_events[i])
  }
  (
    next_state,
    {
      header: tail_header,
      events: tail_events,
      errors: tail_errors,
      partial_tail,
    },
    fresh_events,
  )
}
