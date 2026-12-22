// Pure FIFO input queue with one-in-flight ordering, 64 KiB text coalescing,
// separate base64 binary framing, and 4 MiB / 4096-chunk backpressure.
// Uses a deterministic per-queue sequence number instead of random UUIDs.
// Private to `@pty`: all terminal input flows through `Router`'s single
// `InputWriter` from tab creation through running.

///|
const InputByteLimit : Int32 = 4 * 1024 * 1024

///|
const InputChunkLimit : Int32 = 4096

///|
const InputCoalesceBytes : Int32 = 65536

///|
priv struct InputChunk {
  data : String
  binary : Bool
  bytes : Int32
}

///|
priv struct InputBatch {
  token : String
  chunk : InputChunk
}

///|
/// Exactly one write is in flight for each PTY. Pending input belongs to the
/// tab generation and is discarded with it, never replayed after reconnect.
priv struct InputQueue {
  pending : Array[InputChunk]
  pending_bytes : Int32
  active : InputBatch?
  failure : InputPause?
  next_seq : Int32
}

///|
fn InputQueue::empty() -> InputQueue {
  { pending: [], pending_bytes: 0, active: None, failure: None, next_seq: 0, }
}

///|
/// Pure enqueue used by `Router`'s single input writer. Raises
/// `BufferLimitExceeded` when adding `data` would exceed the byte or chunk
/// limit.
fn InputQueue::enqueue(
  self : InputQueue,
  data : String,
  binary~ : Bool,
) -> InputQueue raise InputWriteFailure {
  guard self.failure is None && !data.is_empty() else { return self }
  let bytes = @utf8.encode(data).length()
  let active_bytes = match self.active {
    Some(batch) => batch.chunk.bytes
    None => 0
  }
  guard bytes <= InputByteLimit - self.pending_bytes - active_bytes &&
    self.pending.length() < InputChunkLimit else {
    raise BufferLimitExceeded
  }
  {
    ..self,
    pending: self.pending + [{ data, binary, bytes, }],
    pending_bytes: self.pending_bytes + bytes,
  }
}

///|
/// Pop the next write batch when no write is in flight and input is not paused.
/// Consecutive text chunks coalesce up to 64 KiB; binary base64 records stay
/// separate so padding and byte-transparent framing are never corrupted.
fn InputQueue::take_next_batch(self : InputQueue) -> (InputBatch, InputQueue)? {
  guard self.active is None &&
    self.failure is None &&
    self.pending.get(0) is Some(first) else {
    return None
  }
  let mut count = 1
  let mut bytes = first.bytes
  let pieces = [first.data]
  if !first.binary {
    while count < self.pending.length() {
      let next = self.pending[count]
      if next.binary || next.bytes > InputCoalesceBytes - bytes {
        break
      }
      pieces.push(next.data)
      bytes += next.bytes
      count += 1
    }
  }
  let chunk : InputChunk = {
    data: pieces.join(""),
    binary: first.binary,
    bytes,
  }
  let seq = self.next_seq + 1
  let batch : InputBatch = { token: "b-\{seq}", chunk, }
  let next_queue : InputQueue = {
    ..self,
    pending: self.pending[count:].to_owned(),
    pending_bytes: self.pending_bytes - bytes,
    active: Some(batch),
    next_seq: seq,
  }
  Some((batch, next_queue))
}

///|
fn InputQueue::clear_active(self : InputQueue) -> InputQueue {
  { ..self, active: None, }
}

///|
fn InputQueue::pause_reconnecting(self : InputQueue) -> InputQueue {
  {
    ..self,
    pending: [],
    pending_bytes: 0,
    active: None,
    failure: Some(Reconnecting),
  }
}

///|
fn InputQueue::pause_failed(
  self : InputQueue,
  message : String,
  keep_active~ : Bool = false,
) -> InputQueue {
  {
    ..self,
    pending: [],
    pending_bytes: 0,
    active: if keep_active {
      self.active
    } else {
      None
    },
    failure: Some(Failed(message)),
  }
}
