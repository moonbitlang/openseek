///|
/// Chunk read returned by a storage backend when refreshing an incremental
/// session log cache entry.
pub(all) enum LogReadChunk {
  Append(Bytes)
  Reset(Bytes)
}

///|
/// One cached parsed session file together with the stat stamp it was built
/// from and any descendant session ids it referenced.
pub(all) struct CachedSession {
  mtime_s : Int64
  mtime_ns : Int32
  size : Int64
  mut last_used : Int64
  incremental : @session_log.IncrementalLog
  parsed : @session_log.ParsedLog
  child_ids : Array[String]
}

///|
/// Bounded LRU cache of incrementally parsed `.jsonl` session transcripts.
pub(all) struct ParsedSessionCache {
  entries : Map[String, CachedSession]
  mut clock : Int64
  max_entries : Int32
}

///|
/// Create an empty session parse cache bounded to `max_entries` (at least 1).
pub fn ParsedSessionCache::new(
  max_entries~ : Int32 = 512,
) -> ParsedSessionCache {
  let limit = if max_entries < 1 { 1 } else { max_entries }
  { entries: Map([]), clock: 0L, max_entries: limit, }
}

///|
fn ParsedSessionCache::next_tick(self : ParsedSessionCache) -> Int64 {
  self.clock = self.clock + 1L
  self.clock
}

///|
fn ParsedSessionCache::evict_if_full(self : ParsedSessionCache) -> Unit {
  guard self.entries.length() >= self.max_entries else { return }
  let items : Array[(String, Int64)] = [
    for path, cached in self.entries => (path, cached.last_used)
  ]
  items.sort_by((a, b) => a.1.compare(b.1))
  let excess = items.length() - self.max_entries + 1
  let drop_count = (items.length() / 2).max(excess)
  for i in 0..<drop_count {
    self.entries.remove(items[i].0)
  }
}

///|
fn merge_child_ids(
  existing : Array[String],
  fresh_events : Array[@agent_session.SessionEvent],
) -> Array[String] {
  if fresh_events.is_empty() {
    return existing
  }
  let added = @trajectory.child_session_ids_from_events(fresh_events)
  if added.is_empty() {
    return existing
  }
  let merged = existing.copy()
  for id in added {
    if !merged.contains(id) {
      merged.push(id)
    }
  }
  merged
}

///|
async fn path_anchored_at(
  file : @fs.File,
  offset : Int64,
  anchor : Bytes,
) -> Bool {
  if anchor.is_empty() {
    return true
  }
  let start = offset - anchor.length().to_int64()
  if start < 0L {
    return false
  }
  let seen = file.at(start).read_exactly(anchor.length()) catch {
      _ => return false
    }
  seen == anchor
}

///|
/// Return `(mtime_sec_opt, mtime_nanos, byte_size)` for `path` without writing
/// any lock file.
pub async fn path_stamp(path : String) -> (Int64?, Int32, Int64) {
  let stamp = @fs.mtime(path) catch { _ => return (None, 0, 0L) }
  let file = @fs.open(path, mode=ReadOnly) catch {
    _ => return (Some(stamp.sec()), stamp.subsec_nanos(), 0L)
  }
  defer file.close()
  let size = file.size() catch { _ => 0L }
  (Some(stamp.sec()), stamp.subsec_nanos(), size)
}

///|
/// Clone mutable slices (`events`, `errors`) when handing a cached parse result
/// back to a caller so `advance_owned` in-place tail appends on a later poll
/// never alias an in-flight snapshot held across an `await`.
fn CachedSession::snapshot(self : CachedSession) -> CachedSession {
  {
    ..self,
    parsed: {
      ..self.parsed,
      events: self.parsed.events.copy(),
      errors: self.parsed.errors.copy(),
    },
  }
}

///|
/// Refresh or reuse a cached parse entry at `(stamp_s, stamp_ns, size)` using
/// caller-supplied `read_chunk(offset, head_anchor, tail_anchor)`.
pub async fn ParsedSessionCache::load_with_reader(
  self : ParsedSessionCache,
  key : String,
  stamp_s : Int64,
  stamp_ns : Int32,
  size : Int64,
  read_chunk : async (Int64, Bytes, Bytes) -> LogReadChunk,
) -> CachedSession {
  let previous = self.entries.get(key)
  match previous {
    Some(cached) if cached.mtime_s == stamp_s &&
      cached.mtime_ns == stamp_ns &&
      cached.size == size => {
      cached.last_used = self.next_tick()
      return cached.snapshot()
    }
    _ => ()
  }
  let (offset, head_anchor, tail_anchor) = match previous {
    Some(cached) =>
      (
        cached.incremental.committed_bytes(),
        cached.incremental.head_anchor(),
        cached.incremental.tail_anchor(),
      )
    None => (0L, b"", b"")
  }
  let (incremental, parsed, child_ids) = match
    read_chunk(offset, head_anchor, tail_anchor) {
    Append(tail_bytes) =>
      match previous {
        Some(cached) => {
          let (next_inc, parsed, fresh_events) = cached.incremental.advance_owned(
            tail_bytes,
          )
          (next_inc, parsed, merge_child_ids(cached.child_ids, fresh_events))
        }
        // Treat a stray `Append` chunk on a cold entry as a full reset rather
        // than crashing on a missing prior parse state.
        None => {
          let (next_inc, parsed, _) = @session_log.IncrementalLog::new().advance(
            tail_bytes,
          )
          (
            next_inc,
            parsed,
            @trajectory.child_session_ids_from_events(parsed.events),
          )
        }
      }
    Reset(full_bytes) => {
      let (next_inc, parsed, _) = @session_log.IncrementalLog::new().advance(
        full_bytes,
      )
      (
        next_inc,
        parsed,
        @trajectory.child_session_ids_from_events(parsed.events),
      )
    }
  }
  self.evict_if_full()
  let entry : CachedSession = {
    mtime_s: stamp_s,
    mtime_ns: stamp_ns,
    size,
    last_used: self.next_tick(),
    incremental,
    parsed,
    child_ids,
  }
  self.entries[key] = entry
  entry.snapshot()
}

///|
/// Lock-free incremental file loader for read-only inspection (`inspect`).
/// Returns `(Some(entry), mtime_s, mtime_ns, size, false)` on success or
/// `(None, mtime_s, mtime_ns, size, true)` when the file cannot be read.
pub async fn ParsedSessionCache::load_file(
  self : ParsedSessionCache,
  path : String,
) -> (CachedSession?, Int64, Int32, Int64, Bool) {
  let (seconds, nanoseconds, size) = path_stamp(path)
  let stamp_s = seconds.unwrap_or(0L)
  let previous = self.entries.get(path)
  match previous {
    Some(cached) if cached.mtime_s == stamp_s &&
      cached.mtime_ns == nanoseconds &&
      cached.size == size => {
      cached.last_used = self.next_tick()
      return (Some(cached.snapshot()), stamp_s, nanoseconds, size, false)
    }
    _ => ()
  }
  let entry = Some(
    self.load_with_reader(path, stamp_s, nanoseconds, size, (
      offset,
      head_anchor,
      tail_anchor,
    ) => {
      let file = @fs.open(path, mode=ReadOnly)
      defer file.close()
      let actual_size = file.size()
      let can_append = offset > 0L &&
        actual_size >= offset &&
        path_anchored_at(file, head_anchor.length().to_int64(), head_anchor) &&
        path_anchored_at(file, offset, tail_anchor)
      if can_append {
        let delta = actual_size - offset
        let tail = if delta == 0L {
          b""
        } else {
          file.at(offset).read_exactly(delta.to_int())
        }
        Append(tail)
      } else {
        let full = if actual_size <= 0L {
          b""
        } else {
          file.at(0L).read_exactly(actual_size.to_int())
        }
        Reset(full)
      }
    }),
  ) catch {
    _ => None
  }
  match entry {
    Some(cached) => (Some(cached), stamp_s, nanoseconds, size, false)
    None => (None, stamp_s, nanoseconds, size, true)
  }
}

///|
/// Short FNV-1a fingerprint over sorted `(path, mtime_sec, mtime_ns, size)`
/// file stamps for unchanged-poll short-circuiting.
pub fn files_token(entries : Array[(String, Int64, Int32, Int64)]) -> String {
  let mut hash = 1469598103934665603L
  for entry in entries {
    for code in @utf8.encode("\{entry.0}|\{entry.1}|\{entry.2}|\{entry.3};") {
      hash = (hash ^ code.to_int64()) * 1099511628211L
    }
  }
  "\{entries.length()}-\{hash}"
}

///|
/// Extract the first user prompt from parsed session events to label a lane.
pub fn first_prompt_of(events : Array[@agent_session.SessionEvent]) -> String {
  for event in events {
    if event.item() is User(message) {
      let content = message.content()
      let text = content.text()
      return if text.is_blank() && !content.is_text_only() {
        "[Image]"
      } else {
        text
      }
    }
  }
  ""
}

///|
/// Build `/api/sessions/<key>` JSON envelope (`found`, `events`, `events_bytes`,
/// or `unchanged` when `known_bytes` matches the file byte size).
pub async fn session_envelope_json(
  path : String,
  known_bytes~ : Int64? = None,
) -> Json {
  let file = @fs.open(path, mode=ReadOnly) catch {
    _ => return { "found": false }
  }
  defer file.close()
  let kind = file.kind()
  guard kind is Regular else { return { "found": false } }
  let actual_size = file.size() catch { _ => return { "found": false } }
  if known_bytes is Some(known) && actual_size == known {
    return @trajectory.unchanged_session_envelope_json(known)
  }
  let bytes = if actual_size <= 0L {
    b""
  } else {
    file.at(0L).read_exactly(actual_size.to_int()) catch {
      _ => return { "found": false }
    }
  }
  let text = @utf8.decode_lossy(bytes)
  @trajectory.session_envelope_json(events=text, byte_length=bytes.length())
}

///|
/// Sort keyed `(path, mtime_sec, mtime_ns, size)` stamps deterministically by
/// sort key and compute the shared `files_token` fingerprint cursor.
pub fn sort_stamp_token(
  stamp_pairs : Array[(String, (String, Int64, Int32, Int64))],
) -> String {
  stamp_pairs.sort_by((a, b) => a.0.compare(b.0))
  let sorted_stamps : Array[(String, Int64, Int32, Int64)] = [
    for pair in stamp_pairs => pair.1
  ]
  files_token(sorted_stamps)
}
