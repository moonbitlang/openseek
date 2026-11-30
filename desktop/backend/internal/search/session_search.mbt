// Host-side conversation body search backed by the pinned MoonBit cli/rg
// runner (through moonx). One connection-owned actor serializes generation
// fences and cancels superseded searches immediately.

///|
const MaxSessionBodySearchSessions : Int32 = 200

///|
const MaxSessionBodySearchLines : Int32 = 50000

///|
const MaxSessionExcerptUnits : Int32 = 140

///|
const SessionExcerptContextBeforeUnits : Int32 = 40

///|
const MaxJsonUnicodeEscapeQueryScalars : Int32 = 64

///|
const SessionSearchDirBatchSize : Int32 = 64

///|
/// One durable session store directory (`<store_root>/sessions` or
/// `<store_root>/archived/sessions`) to scan with `cli/rg`.
pub(all) struct SessionSearchStore {
  workspace : String
  sessions_dir : @pathx.Absolute
  archived : Bool
}

///|
/// One verified user/assistant body match for a durable conversation.
pub(all) struct SessionBodyHit {
  workspace : String
  archived : Bool
  session : String
  excerpt : @protocol.SessionSearchExcerpt
}

///|
pub(all) struct SessionBodySearchResult {
  hits : Array[SessionBodyHit]
  has_more : Bool
  error : @protocol.SessionSearchError?
}

///|
priv enum SessionSearchOutcome {
  SessionSearchFinished(@protocol.SessionSearchReply)
  SessionSearchFailed(String)
}

///|
priv struct RunningSessionSearch {
  generation : Int32
  reply : @async.Queue[@protocol.SessionSearchReply]
  task : @async.Task[Unit]
}

///|
priv enum SessionSearchRequest {
  Run(
    generation~ : Int32,
    work~ : async () -> @protocol.SessionSearchReply,
    reply~ : @async.Queue[@protocol.SessionSearchReply],
  )
  Cancel(generation~ : Int32, reply~ : @async.Queue[Unit])
  Finished(generation~ : Int32, outcome~ : SessionSearchOutcome)
}

///|
/// Connection-owned actor that serializes `session.search` generations and
/// cancels superseded or explicitly cancelled host searches.
struct SessionSearchService {
  requests : @async.Queue[SessionSearchRequest]
}

///|
pub fn SessionSearchService::SessionSearchService() -> SessionSearchService {
  { requests: Queue(kind=Blocking(64)), }
}

///|
fn cancelled_session_search_reply(
  generation : Int32,
) -> @protocol.SessionSearchReply {
  {
    hits: [],
    errors: [],
    has_more: false,
    generation,
    cancelled: true,
    body_error: None,
  }
}

///|
async fn cancel_running_session_search(running : RunningSessionSearch) -> Unit {
  running.task.cancel()
  running.reply.put(cancelled_session_search_reply(running.generation)) catch {
    _ => ()
  }
}

///|
pub async fn SessionSearchService::execute(
  self : SessionSearchService,
  generation : Int32,
  work : async () -> @protocol.SessionSearchReply,
) -> @protocol.SessionSearchReply {
  let reply : @async.Queue[@protocol.SessionSearchReply] = Queue(
    kind=Blocking(1),
  )
  self.requests.put(Run(generation~, work~, reply~))
  reply.get()
}

///|
pub async fn cancel_session_search(
  service : SessionSearchService,
  payload : @protocol.CancelSessionSearchPayload,
) -> @protocol.EmptyReply {
  let reply : @async.Queue[Unit] = Queue(kind=Blocking(1))
  service.requests.put(Cancel(generation=payload.generation, reply~))
  reply.get()
  Acknowledged
}

///|
pub async fn SessionSearchService::run(self : SessionSearchService) -> Unit {
  @async.with_task_group(group => {
    let mut running : RunningSessionSearch? = None
    let mut cancelled_through : Int32 = -1
    for ;; {
      match self.requests.get() {
        Run(generation~, work~, reply~) => {
          // Generation 0 is reserved for legacy/unsequenced callers so they
          // still run without being fenced out by earlier unsequenced calls.
          let sequenced = generation > 0
          if sequenced && cancelled_through >= generation {
            reply.put(cancelled_session_search_reply(generation))
            continue
          }
          if running is Some(previous) {
            if sequenced && generation <= previous.generation {
              reply.put(cancelled_session_search_reply(generation))
              continue
            }
            cancel_running_session_search(previous)
            running = None
          }
          let task = group.spawn(no_wait=true, allow_failure=true, () => {
            let outcome = SessionSearchFinished(work()) catch {
              error =>
                SessionSearchFailed("Conversation search failed: \{error}")
            }
            self.requests.put(Finished(generation~, outcome~))
          })
          running = Some({ generation, reply, task, })
        }
        Cancel(generation~, reply~) => {
          if generation > cancelled_through {
            cancelled_through = generation
          }
          if running is Some(current) && current.generation <= generation {
            cancel_running_session_search(current)
            running = None
          }
          reply.put(())
        }
        Finished(generation~, outcome~) => {
          guard running is Some(current) && current.generation == generation else {
            continue
          }
          running = None
          let response : @protocol.SessionSearchReply = match outcome {
            SessionSearchFinished(result) => result
            SessionSearchFailed(message) =>
              {
                hits: [],
                errors: [],
                has_more: false,
                generation,
                cancelled: false,
                body_error: Some({ code: "search_failed", message, }),
              }
          }
          current.reply.put(response) catch {
            _ => ()
          }
        }
      }
    }
  })
}

///|
fn hex_digit_lower(nibble : Int32) -> Char {
  match nibble & 0xf {
    0 => '0'
    1 => '1'
    2 => '2'
    3 => '3'
    4 => '4'
    5 => '5'
    6 => '6'
    7 => '7'
    8 => '8'
    9 => '9'
    10 => 'a'
    11 => 'b'
    12 => 'c'
    13 => 'd'
    14 => 'e'
    _ => 'f'
  }
}

///|
fn write_hex4(out : StringBuilder, value : Int32) -> Unit {
  out.write_char(hex_digit_lower((value >> 12) & 0xf))
  out.write_char(hex_digit_lower((value >> 8) & 0xf))
  out.write_char(hex_digit_lower((value >> 4) & 0xf))
  out.write_char(hex_digit_lower(value & 0xf))
}

///|
fn write_regex_escaped_char(out : StringBuilder, ch : Char) -> Unit {
  match ch {
    '\\'
    | '.'
    | '+'
    | '*'
    | '?'
    | '('
    | ')'
    | '|'
    | '['
    | ']'
    | '{'
    | '}'
    | '^'
    | '$' => {
      out.write_char('\\')
      out.write_char(ch)
    }
    _ => out.write_char(ch)
  }
}

///|
/// Build a case-insensitive regex for `cli/rg` that matches serialized JSON
/// string representations of `query`, including standard JSON escapes (`\"`,
/// `\\`, `\/`, `\n`, `\r`, `\t`, `\b`, `\f`) and `\uXXXX` / surrogate-pair
/// escapes so JSON serialization never hides a match.
fn json_escape_aware_rg_pattern(query : String) -> String {
  let out = StringBuilder()
  let mut scalars = 0
  for ch in query {
    scalars += 1
    let code = ch.to_int()
    match ch {
      '"' => out.write_string("(?:\\\\\"|\\\\u0022)")
      '\\' => out.write_string("(?:\\\\\\\\|\\\\u005c)")
      '/' => out.write_string("(?:\\\\?/|\\\\u002f)")
      '\n' => out.write_string("(?:\\\\n|\\\\u000a)")
      '\r' => out.write_string("(?:\\\\r|\\\\u000d)")
      '\t' => out.write_string("(?:\\\\t|\\\\u0009)")
      '\b' => out.write_string("(?:\\\\b|\\\\u0008)")
      '\f' => out.write_string("(?:\\\\f|\\\\u000c)")
      '<' => out.write_string("(?:<|\\\\u003c)")
      '>' => out.write_string("(?:>|\\\\u003e)")
      '&' => out.write_string("(?:&|\\\\u0026)")
      _ if code < 0x20 => {
        out.write_string("\\\\u")
        write_hex4(out, code)
      }
      _ if code >= 0x80 && scalars <= MaxJsonUnicodeEscapeQueryScalars => {
        out.write_string("(?:")
        write_regex_escaped_char(out, ch)
        out.write_string("|\\\\u")
        if code <= 0xffff {
          write_hex4(out, code)
        } else {
          let adjusted = code - 0x10000
          let hi = 0xd800 + (adjusted >> 10)
          let lo = 0xdc00 + (adjusted & 0x3ff)
          write_hex4(out, hi)
          out.write_string("\\\\u")
          write_hex4(out, lo)
        }
        out.write_char(')')
      }
      _ => write_regex_escaped_char(out, ch)
    }
  }
  out.to_string()
}

///|
/// Strip internal `<user_mentions>` XML envelopes while preserving the user's
/// typed prompt and any explicit `<user_comment>` bodies inside annotations.
fn strip_user_mentions_envelope(text : String) -> String {
  let trimmed = text.trim_end()
  guard trimmed.has_suffix("</user_mentions>") else { return text }
  let (before, block) = if trimmed.has_prefix("<user_mentions>\n") {
    ("", trimmed)
  } else if trimmed.find("\n\n<user_mentions>\n") is Some(idx) {
    (trimmed[:idx].to_owned(), trimmed[idx + 2:])
  } else if trimmed.find("\n<user_mentions>\n") is Some(idx) {
    (trimmed[:idx].to_owned(), trimmed[idx + 1:])
  } else {
    return text
  }
  let parts : Array[String] = []
  if !before.is_blank() {
    parts.push(before)
  }
  // Extract verbatim `<user_comment>...</user_comment>` lines if any.
  let open_tag = "<user_comment>\n"
  let close_tag = "\n</user_comment>"
  let mut cursor : StringView = block
  for ;; {
    guard cursor.find(open_tag) is Some(start) else { break }
    let after_open = cursor[start + open_tag.length():]
    guard after_open.find(close_tag) is Some(end) else { break }
    let comment = after_open[:end].to_owned()
    if !comment.is_blank() {
      parts.push(comment)
    }
    cursor = after_open[end + close_tag.length():]
  }
  parts.join("\n")
}

///|
/// Convert a persisted user prompt string into the text a user actually sees
/// in the conversation transcript, stripping internal protocol envelopes and
/// shell command output payloads.
fn visible_user_text(raw : String) -> String {
  if @message_context.parse(raw) is Some(context) {
    return match context {
      Message(text~, ..) => strip_user_mentions_envelope(text)
      DeliveryResult(..) => ""
      UserQuestionResponse(answers=Some(answers), ..) => {
        let values : Array[String] = []
        for _, answer in answers {
          if !answer.is_blank() {
            values.push(answer)
          }
        }
        values.join(" ")
      }
      UserQuestionResponse(answers=None, ..) => ""
    }
  }
  if @command_context.parse(raw) is Some(shell) {
    return "$ \{shell.command}"
  }
  strip_user_mentions_envelope(raw)
}

///|
/// Extract visible text parts from a persisted `user` message `content` JSON
/// value without decoding base64 image payloads.
fn extract_user_content_text(content : Json) -> String? {
  if content is String(text) {
    return Some(visible_user_text(text))
  }
  guard content is Array(parts) else { return None }
  let texts : Array[String] = []
  for part in parts {
    if part is { "type": "text", "text": String(text), .. } {
      let visible = visible_user_text(text)
      if !visible.is_empty() {
        texts.push(visible)
      }
    }
  }
  Some(texts.join("\n"))
}

///|
/// Decode a single JSONL transcript line and return `(role, visible_text)`
/// only for persisted `user` and `assistant` messages. Header records,
/// `tool_result`, `runtime_notice`, `summary`, `terminal`, `tool_calls`, and
/// `reasoning_content` all return `None`.
fn extract_visible_message_text(
  line : String,
) -> (@protocol.SessionSearchRole, String)? {
  let json = @json.parse(line) catch { _ => return None }
  guard json
    is { "item": { "kind": String(kind), "payload": Object(payload), .. }, .. } else {
    return None
  }
  match kind {
    "user" => {
      guard payload.get("content") is Some(content) &&
        extract_user_content_text(content) is Some(text) &&
        !text.is_empty() else {
        return None
      }
      Some((User, text))
    }
    "assistant" => {
      guard payload.get("content") is Some(String(text)) && !text.is_empty() else {
        return None
      }
      Some((Assistant, text))
    }
    _ => None
  }
}

///|
/// Collapse whitespace runs (including newlines and tabs) into single spaces
/// for compact single-line sidebar excerpts.
fn normalize_excerpt_whitespace(text : String) -> String {
  let out = StringBuilder()
  let mut in_space = false
  let mut started = false
  for ch in text {
    if ch is (' ' | '\t' | '\n' | '\r' | '\f') {
      if started {
        in_space = true
      }
    } else {
      if in_space {
        out.write_char(' ')
        in_space = false
      }
      out.write_char(ch)
      started = true
    }
  }
  out.to_string()
}

///|
/// Find a case-insensitive substring match of `needle` (already trimmed and
/// non-empty) inside `haystack`, returning `(start, end)` UTF-16 offsets in
/// `haystack`. Handles the common case where `to_lower()` preserves UTF-16
/// length, and falls back safely if case-folding changes length.
fn find_case_insensitive_span(
  haystack : String,
  needle : String,
) -> (Int32, Int32)? {
  let lower_needle = needle.to_lower()
  guard !lower_needle.is_empty() else { return None }
  let lower_haystack = haystack.to_lower()
  guard lower_haystack.find(lower_needle) is Some(start) else { return None }
  let end = start + lower_needle.length()
  if lower_haystack.length() == haystack.length() {
    return Some((start, end))
  }
  // Fallback when case folding changed string length (e.g. 'İ'): map the
  // matched offset in `lower_haystack` back to UTF-16 code units in `haystack`.
  let mut lower_pos = 0
  let mut orig_pos = 0
  let mut mapped_start : Int32? = None
  let mut mapped_end : Int32? = None
  for ch in haystack {
    let ch_len = ch.utf16_len()
    let folded_len = ch.to_string().to_lower().length()
    if mapped_start is None && lower_pos >= start {
      mapped_start = Some(orig_pos)
    }
    lower_pos += folded_len
    orig_pos += ch_len
    if mapped_end is None && lower_pos >= end {
      mapped_end = Some(orig_pos)
      break
    }
  }
  match (mapped_start, mapped_end) {
    (Some(s), Some(e)) if e >= s => Some((s, e))
    _ => None
  }
}

///|
/// Verify that `visible_text` actually contains `query` (case-insensitively)
/// and slice a bounded, surrogate-safe single-line excerpt with exact match
/// offsets.
fn build_session_excerpt(
  visible_text : String,
  query : String,
  role : @protocol.SessionSearchRole,
) -> @protocol.SessionSearchExcerpt? {
  // First verify against the decoded text directly (or normalized whitespace
  // when a query contains spaces matching collapsed line breaks).
  let normalized = normalize_excerpt_whitespace(visible_text)
  let normalized_query = normalize_excerpt_whitespace(query)
  guard find_case_insensitive_span(visible_text, query) is Some(_) else {
    return None
  }
  let (match_start, match_end) = match
    find_case_insensitive_span(normalized, normalized_query) {
    Some(span) => span
    None =>
      // Fallback if normalization separated a control char: use raw single-line slice.
      match find_case_insensitive_span(visible_text, query) {
        Some(span) => span
        None => return None
      }
  }
  let source = if find_case_insensitive_span(normalized, normalized_query)
    is Some(_) {
    normalized
  } else {
    visible_text
  }
  if source.length() <= MaxSessionExcerptUnits {
    return Some({ text: source, role, match_start, match_end, })
  }
  let mut slice_start = safe_utf16_start(
    source,
    (match_start - SessionExcerptContextBeforeUnits).max(0),
  )
  let mut slice_end = safe_utf16_end(
    source,
    (slice_start + MaxSessionExcerptUnits).min(source.length()),
  )
  if match_end > slice_end {
    slice_end = safe_utf16_end(source, match_end)
    slice_start = safe_utf16_start(
      source,
      (slice_end - MaxSessionExcerptUnits).max(0),
    )
  }
  // Trim to word boundaries slightly when truncating, without cutting the match.
  if slice_start > 0 {
    let probe_end = match_start.min(slice_start + 16)
    if source[slice_start:probe_end].find(" ") is Some(space_offset) &&
      slice_start + space_offset + 1 <= match_start {
      slice_start = slice_start + space_offset + 1
    }
  }
  let prefix = if slice_start > 0 { "…" } else { "" }
  let suffix = if slice_end < source.length() { "…" } else { "" }
  let body = source[slice_start:slice_end].to_owned()
  let adjusted_start = (match_start - slice_start).max(0) + prefix.length()
  let adjusted_end = (match_end - slice_start).max(0).min(body.length()) +
    prefix.length()
  Some({
    text: prefix + body + suffix,
    role,
    match_start: adjusted_start,
    match_end: adjusted_end,
  })
}

///|
priv struct IndexedSearchStore {
  workspace : String
  archived : Bool
  normalized_dir : String
}

///|
fn normalize_native_path(path : String) -> String {
  let path = if @async.platform is Windows {
    path.replace_all(old="\\", new="/")
  } else {
    path
  }
  let mut trimmed = path
  while trimmed.length() > 1 && trimmed.has_suffix("/") {
    trimmed = trimmed[:trimmed.length() - 1].to_owned()
  }
  trimmed
}

///|
fn index_search_stores(
  stores : Array[SessionSearchStore],
) -> Array[IndexedSearchStore] {
  let indexed : Array[IndexedSearchStore] = stores.map(store => {
    workspace: store.workspace,
    archived: store.archived,
    normalized_dir: normalize_native_path(store.sessions_dir.to_string()),
  })
  // Longest directory prefix wins when workspaces are nested.
  indexed.sort_by((a, b) => {
    b.normalized_dir.length().compare(a.normalized_dir.length())
  })
  indexed
}

///|
/// Resolve a `cli/rg` matched file path to `(workspace, archived, session_id)`
/// only when it matches the durable `<sessions_dir>/<id>/openseek_session-<id>.jsonl`
/// store layout.
fn resolve_session_hit_path(
  matched_path : String,
  indexed_stores : Array[IndexedSearchStore],
) -> (String, Bool, String)? {
  let normalized = normalize_native_path(matched_path)
  for store in indexed_stores {
    let prefix = store.normalized_dir + "/"
    guard normalized.strip_prefix(prefix) is Some(relative) else { continue }
    let relative = relative.to_owned()
    guard relative.split_once("/") is Some((session_id, file_name)) else {
      return None
    }
    let session_id = session_id.to_owned()
    let file_name = file_name.to_owned()
    if session_id.is_empty() ||
      session_id == "." ||
      session_id == ".." ||
      file_name.contains("/") {
      return None
    }
    if file_name == "openseek_session-\{session_id}.jsonl" {
      return Some((store.workspace, store.archived, session_id))
    }
    return None
  }
  None
}

///|
fn session_body_search_args(
  pattern : String,
  dirs : Array[String],
) -> Array[String] {
  let args : Array[String] = [
    "--ignore-case",
    "--hidden",
    "--no-ignore",
    "--no-config",
    "--no-ignore-global",
    "--crlf",
    "--max-filesize",
    MaxTextSearchFileSizeBytes,
    "-g",
    "openseek_session-*.jsonl",
    "--regexp",
    pattern,
    "--json",
    "--",
  ]
  args.append(dirs)
  args
}

///|
/// Run `cli/rg@0.1.1` (through `moonx`) across the provided session store
/// directories, decode candidate JSONL lines, verify visible user/assistant
/// message text, and return the first verified match per conversation.
pub async fn search_session_bodies(
  command : @moonbit.MoonxProvider,
  stores : Array[SessionSearchStore],
  query~ : String,
  max_sessions~ : Int32 = MaxSessionBodySearchSessions,
) -> SessionBodySearchResult {
  let trimmed = query.trim().to_owned()
  guard !trimmed.is_empty() && !stores.is_empty() else {
    return { hits: [], has_more: false, error: None, }
  }
  let existing : Array[SessionSearchStore] = []
  for store in stores {
    let path = store.sessions_dir.to_string()
    let exists = (@fs.kind(path) is Directory) catch { _ => false }
    if exists {
      existing.push(store)
    }
  }
  guard !existing.is_empty() else {
    return { hits: [], has_more: false, error: None, }
  }
  let provider = command.resolve() catch {
    error =>
      return {
        hits: [],
        has_more: false,
        error: Some({
          code: "rg_unavailable",
          message: "Cannot resolve the MoonBit toolchain for conversation search: \{error}",
        }),
      }
  }
  let indexed_stores = index_search_stores(existing)
  let pattern = json_escape_aware_rg_pattern(trimmed)
  let limit = max_sessions.max(1).min(MaxSessionBodySearchSessions)
  let hits : Array[SessionBodyHit] = []
  let matched_keys : Map[String, Bool] = Map([])
  let mut has_more = false
  let mut scanned_lines = 0
  let mut fatal_error : @protocol.SessionSearchError? = None
  let mut batch_start = 0
  while batch_start < existing.length() && !has_more && fatal_error is None {
    let batch_end = (batch_start + SessionSearchDirBatchSize).min(
      existing.length(),
    )
    let dirs : Array[String] = []
    for index in batch_start..<batch_end {
      dirs.push(existing[index].sessions_dir.to_string())
    }
    let cwd = dirs[0]
    let (stdout_reader, child_stdout) = @process.read_from_process()
    let (stderr_reader, child_stderr) = @process.read_from_process()
    let (stdin_reader, stdin_writer) = @process.write_to_process()
    stdin_writer.close()
    let mut batch_limit_hit = false
    let mut got_output = false
    @async.with_task_group(group => {
      let process = try {
        defer stdin_reader.close()
        defer child_stdout.close()
        defer child_stderr.close()
        errdefer stdout_reader.close()
        errdefer stderr_reader.close()
        @process.spawn(
          group,
          provider.command,
          rg_args(session_body_search_args(pattern, dirs)),
          inherit_env=false,
          extra_env=provider.environment,
          stdin=Shared(stdin_reader),
          stdout=Shared(child_stdout),
          stderr=Shared(child_stderr),
          cwd~,
          no_console_window=true,
          cancel_handler=@process.hard_cancel(),
          no_wait=true,
        )
      } catch {
        error => {
          fatal_error = Some({
            code: "rg_unavailable",
            message: "Cannot start conversation search: \{error}",
          })
          return
        }
      }
      let stderr_task = group.spawn(() => {
        defer stderr_reader.close()
        let retained = @buffer.Buffer(capacity=4096)
        let mut retained_bytes = 0
        for ;; {
          guard stderr_reader.read() is Some(chunk) else { break }
          if retained_bytes < MaxTextSearchStderrBytes {
            let length = chunk
              .length()
              .min(MaxTextSearchStderrBytes - retained_bytes)
            retained.write_bytesview(chunk[:length])
            retained_bytes += length
          }
        }
        @utf8.decode_lossy(retained.contents())
      })
      defer stdout_reader.close()
      for ;; {
        let line = stdout_reader.text.read_until("\n")
        guard line is Some(line) else { break }
        got_output = true
        guard parse_ripgrep_match(line) is Some(parsed) else { continue }
        scanned_lines += 1
        if scanned_lines > MaxSessionBodySearchLines {
          batch_limit_hit = true
          has_more = true
          process.cancel()
          break
        }
        guard resolve_session_hit_path(parsed.path, indexed_stores)
          is Some((workspace, archived, session)) else {
          continue
        }
        let key = "\{workspace}\u{0}\{archived}\u{0}\{session}"
        if matched_keys.contains(key) {
          continue
        }
        guard extract_visible_message_text(parsed.line) is Some((role, visible)) else {
          continue
        }
        guard build_session_excerpt(visible, trimmed, role) is Some(excerpt) else {
          continue
        }
        if hits.length() >= limit {
          batch_limit_hit = true
          has_more = true
          process.cancel()
          break
        }
        matched_keys[key] = true
        hits.push({ workspace, archived, session, excerpt, })
      }
      let exit_code = process.wait() catch {
        _ if batch_limit_hit => 0
        _ => 2
      }
      let stderr = stderr_task.wait() catch { _ => "" }
      if text_search_exit_is_fatal(exit_code, batch_limit_hit, got_output) {
        let (code, message) = text_search_error(stderr)
        fatal_error = Some({ code, message, })
      }
    })
    batch_start = batch_end
  }
  { hits, has_more, error: fatal_error, }
}
