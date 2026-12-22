///|
const InputByteLimit : Int32 = 4 * 1024 * 1024

///|
const InputChunkLimit = 4096

///|
const InputBufferLimitMessage = "Terminal input buffer limit exceeded; queued input was discarded"

///|
#derive(Eq)
priv struct InputChunk {
  data : String
  binary : Bool
  bytes : Int32
}

///|
#derive(Eq)
priv struct InputBatch {
  token : String
  chunk : InputChunk
}

///|
/// Keep transport loss distinct until the terminal state handles the reply.
priv enum InputWriteFailure {
  ConnectionLost
  WriteFailed(String)
  BufferLimitExceeded
}

///|
#derive(Eq)
priv enum InputPause {
  Reconnecting
  Failed(String)
}

///|
/// Exactly one write is in flight for each PTY. Pending input belongs to the
/// tab generation and is discarded with it, never replayed after reconnect.
#derive(Eq)
priv struct InputQueue {
  pending : Array[InputChunk]
  pending_bytes : Int32
  active : InputBatch?
  failure : InputPause?
}

///|
fn InputQueue::empty() -> InputQueue {
  { pending: [], pending_bytes: 0, active: None, failure: None, }
}

///|
/// Pure enqueue shared by both the state-backed pre-open queue and `term_host`'s
/// zero-update direct-input fast path. Returns `Err(BufferLimitExceeded)` when
/// adding `data` would exceed the byte or chunk limit.
fn InputQueue::enqueue(
  self : InputQueue,
  data : String,
  binary~ : Bool,
) -> Result[InputQueue, InputWriteFailure] {
  guard self.failure is None && !data.is_empty() else { return Ok(self) }
  let bytes = @utf8.encode(data).length()
  let active_bytes = match self.active {
    Some(batch) => batch.chunk.bytes
    None => 0
  }
  guard bytes <= InputByteLimit - self.pending_bytes - active_bytes &&
    self.pending.length() < InputChunkLimit else {
    return Err(BufferLimitExceeded)
  }
  Ok({
    ..self,
    pending: self.pending + [{ data, binary, bytes, }],
    pending_bytes: self.pending_bytes + bytes,
  })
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
      if next.binary || next.bytes > 65536 - bytes {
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
  let batch : InputBatch = { token: @uuid.mint(), chunk, }
  let next_queue : InputQueue = {
    ..self,
    pending: self.pending[count:].to_owned(),
    pending_bytes: self.pending_bytes - bytes,
    active: Some(batch),
  }
  Some((batch, next_queue))
}

///|
fn pause_input_reason(failure : InputWriteFailure) -> String? {
  match failure {
    ConnectionLost => None
    BufferLimitExceeded => Some(InputBufferLimitMessage)
    WriteFailed(message) =>
      Some("Terminal write failed (delivery may be incomplete): " + message)
  }
}

///|
fn pause_input(
  dispatch : @cmd.Emit[Msg],
  tab : Tab,
  message : String,
) -> (@cmd.Cmd, Tab) {
  let message = "\{message}; input is paused. Close this terminal and open a new one."
  (
    dispatch(InputFailed(message~)),
    {
      ..tab,
      input: {
        pending: [],
        pending_bytes: 0,
        active: tab.input.active,
        failure: Some(Failed(message)),
      },
    },
  )
}

///|
fn start_input(dispatch : @cmd.Emit[Msg], tab : Tab) -> (@cmd.Cmd, Tab) {
  guard tab.status is TabRunning && tab.id is Some(id) else {
    return (@cmd.none, tab)
  }
  guard tab.input.take_next_batch() is Some((batch, input)) else {
    return (@cmd.none, tab)
  }
  let tab = { ..tab, input, }
  (send_input(dispatch, tab.workspace.channel(), tab.key, id, batch), tab)
}

///|
fn queue_input(
  dispatch : @cmd.Emit[Msg],
  tab : Tab,
  data : String,
  binary : Bool,
) -> (@cmd.Cmd, Tab) {
  guard tab.input.failure is None && !data.is_empty() else {
    return (@cmd.none, tab)
  }
  match tab.input.enqueue(data, binary~) {
    Err(_) => pause_input(dispatch, tab, InputBufferLimitMessage)
    Ok(input) => start_input(dispatch, { ..tab, input, })
  }
}

///|
fn apply_input_failure(
  dispatch : @cmd.Emit[Msg],
  tab : Tab,
  failure : InputWriteFailure,
) -> (@cmd.Cmd, Tab) {
  match pause_input_reason(failure) {
    None =>
      (
        @cmd.none,
        {
          ..tab,
          input: {
            pending: [],
            pending_bytes: 0,
            active: None,
            failure: Some(Reconnecting),
          },
        },
      )
    Some(message) =>
      if tab.input.failure is Some(_) {
        (@cmd.none, tab)
      } else {
        pause_input(dispatch, tab, message)
      }
  }
}

///|
fn finish_input(
  dispatch : @cmd.Emit[Msg],
  state : State,
  key : String,
  id : String,
  token : String,
  result : Result[Unit, InputWriteFailure],
) -> (@cmd.Cmd, State) {
  guard state.tab_by_key(key) is Some(tab) &&
    tab.id == Some(id) &&
    tab.input.active is Some(batch) &&
    batch.token == token else {
    return (@cmd.none, state)
  }
  let tab = { ..tab, input: { ..tab.input, active: None, }, }
  let (cmd, tab) = match result {
    Ok(_) => start_input(dispatch, tab)
    Err(failure) => apply_input_failure(dispatch, tab, failure)
  }
  (cmd, state.replace_tab(tab))
}
