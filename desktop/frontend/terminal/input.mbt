///|
const InputByteLimit : Int32 = 4 * 1024 * 1024

///|
const InputChunkLimit = 4096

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
#derive(Eq)
pub(all) enum InputWriteFailure {
  ConnectionLost
  WriteFailed(String)
  /// The queue reached its byte or event limit; its unsent tail was dropped.
  BufferFull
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
/// The next write from a non-empty queue and how many queued events it
/// consumes. Consecutive text events coalesce up to 64 KiB. Binary base64
/// records remain separate: concatenating encoded strings would corrupt
/// padding and their byte-transparent meaning.
fn next_batch(pending : Array[InputChunk]) -> (InputChunk, Int32) {
  let first = pending[0]
  let mut count = 1
  let mut bytes = first.bytes
  let pieces = [first.data]
  if !first.binary {
    while count < pending.length() {
      let next = pending[count]
      if next.binary || next.bytes > 65536 - bytes {
        break
      }
      pieces.push(next.data)
      bytes += next.bytes
      count += 1
    }
  }
  ({ data: pieces.join(""), binary: first.binary, bytes, }, count)
}

///|
/// Whether one more input event of `bytes` fits beside what is queued and in
/// flight.
fn input_fits(
  bytes : Int32,
  pending_bytes~ : Int32,
  pending_events~ : Int32,
  active_bytes~ : Int32,
) -> Bool {
  bytes <= InputByteLimit - pending_bytes - active_bytes &&
  pending_events < InputChunkLimit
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
  let queue = tab.input
  guard tab.status is TabRunning &&
    tab.id is Some(id) &&
    queue.active is None &&
    queue.failure is None &&
    !queue.pending.is_empty() else {
    return (@cmd.none, tab)
  }
  // Coalesce consecutive text events once, when the previous write finishes.
  let (chunk, count) = next_batch(queue.pending)
  let bytes = chunk.bytes
  let batch : InputBatch = { token: @uuid.mint(), chunk, }
  let tab = {
    ..tab,
    input: {
      ..queue,
      pending: queue.pending[count:].to_owned(),
      pending_bytes: queue.pending_bytes - bytes,
      active: Some(batch),
    },
  }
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
  let bytes = @utf8.encode(data).length()
  let active_bytes = match tab.input.active {
    Some(batch) => batch.chunk.bytes
    None => 0
  }
  guard input_fits(
    bytes,
    pending_bytes=tab.input.pending_bytes,
    pending_events=tab.input.pending.length(),
    active_bytes~,
  ) else {
    return stop_input(dispatch, tab, BufferFull)
  }
  let tab = {
    ..tab,
    input: {
      ..tab.input,
      pending: tab.input.pending + [{ data, binary, bytes, }],
      pending_bytes: tab.input.pending_bytes + bytes,
    },
  }
  start_input(dispatch, tab)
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
    Err(failure) => stop_input(dispatch, tab, failure)
  }
  (cmd, state.replace_tab(tab))
}

///|
/// Pause a tab's input after `failure`, discarding its unsent tail. A lost
/// connection waits quietly for the channel's own recovery; any other failure
/// is reported once. A write still in flight settles normally.
fn stop_input(
  dispatch : @cmd.Emit[Msg],
  tab : Tab,
  failure : InputWriteFailure,
) -> (@cmd.Cmd, Tab) {
  match failure {
    ConnectionLost =>
      (
        @cmd.none,
        {
          ..tab,
          input: {
            pending: [],
            pending_bytes: 0,
            active: tab.input.active,
            failure: Some(Reconnecting),
          },
        },
      )
    _ if tab.input.failure is Some(_) => (@cmd.none, tab)
    WriteFailed(message) =>
      pause_input(
        dispatch,
        tab,
        "Terminal write failed (delivery may be incomplete): " + message,
      )
    BufferFull =>
      pause_input(
        dispatch, tab, "Terminal input buffer limit exceeded; queued input was discarded",
      )
  }
}

///|
/// A direct write (see `DirectInput`) failed or overflowed. The tab's input
/// pauses exactly as it would for a queued write; a stale report, for a tab
/// that was replaced or has already paused, changes nothing.
fn direct_input_failed(
  dispatch : @cmd.Emit[Msg],
  state : State,
  key : String,
  id : String,
  failure : InputWriteFailure,
) -> (@cmd.Cmd, State) {
  guard state.tab_by_key(key) is Some(tab) &&
    tab.id == Some(id) &&
    tab.input.failure is None else {
    return (@cmd.none, state)
  }
  let (cmd, tab) = stop_input(dispatch, tab, failure)
  (cmd, state.replace_tab(tab))
}

///|
/// A running tab's keystrokes once its queued input has drained, written
/// straight from the emulator's callbacks without entering the update loop.
/// Rabbita re-renders and diffs the whole document after any message, so
/// routing each keystroke (and each write's reply) through it used to cost
/// every keystroke one or two application-wide renders on the frame that
/// should show the echo.
///
/// The root `InputQueue` still owns the tab: it projects an `InputRoute` only
/// while the tab runs with an idle queue and no failure, and it handles every
/// failure reported here. The rules match the root queue's: one write in
/// flight, consecutive text events coalesced, the same limits, and nothing
/// replayed after a failure.
priv struct DirectInput {
  route : InputRoute
  mut pending : Array[InputChunk]
  mut pending_bytes : Int32
  /// The size of the write in flight, if any.
  mut active_bytes : Int32?
}

///|
/// Where a running tab's keystrokes go while it has no queued input.
#derive(Eq)
priv struct InputRoute {
  channel : Connection
  id : String
}

///|
/// The tabs whose input may bypass the update loop: running, with an idle
/// root queue and no failure. A channel that lost its terminals stays on the
/// root path, whose first accepted input clears the reconnect notice; an
/// opening tab's input waits in the root queue until `Opened` flushes it.
fn State::input_routes(self : State) -> Map[String, InputRoute] {
  let routes : Map[String, InputRoute] = Map([])
  for tab in self.tabs {
    let channel = tab.workspace.channel()
    if tab.id is Some(id) &&
      tab.status is TabRunning &&
      tab.input == InputQueue::empty() &&
      !self.interrupted_channels.contains(channel) {
      routes[tab.key] = { channel, id, }
    }
  }
  routes
}

///|
/// Accept one input event from `key`'s emulator: write it directly when the
/// tab has a route, otherwise hand it to the root queue as before.
fn TermHost::input(
  self : TermHost,
  scheduler : &@cmd.Scheduler,
  dispatch : @cmd.Emit[Msg],
  key : String,
  data : String,
  binary~ : Bool,
) -> Unit {
  guard !data.is_empty() else { return }
  let writer = match self.writers.get(key) {
    Some(writer) => writer
    None =>
      match self.input_routes.get(key) {
        Some(route) => {
          let writer : DirectInput = {
            route,
            pending: [],
            pending_bytes: 0,
            active_bytes: None,
          }
          self.writers[key] = writer
          writer
        }
        None => {
          let msg = if binary {
            BinaryInput(key~, data~)
          } else {
            UserInput(key~, data~)
          }
          scheduler.add(dispatch(msg))
          return
        }
      }
  }
  let bytes = @utf8.encode(data).length()
  guard input_fits(
    bytes,
    pending_bytes=writer.pending_bytes,
    pending_events=writer.pending.length(),
    active_bytes=writer.active_bytes.unwrap_or(0),
  ) else {
    self.stop_direct(scheduler, dispatch, key, writer, BufferFull)
    return
  }
  writer.pending.push({ data, binary, bytes, })
  writer.pending_bytes += bytes
  self.write_next(scheduler, dispatch, key, writer)
}

///|
/// Start the next coalesced write unless one is already in flight.
fn TermHost::write_next(
  self : TermHost,
  scheduler : &@cmd.Scheduler,
  dispatch : @cmd.Emit[Msg],
  key : String,
  writer : DirectInput,
) -> Unit {
  guard writer.active_bytes is None && !writer.pending.is_empty() else {
    return
  }
  let (chunk, count) = next_batch(writer.pending)
  writer.pending = writer.pending[count:].to_owned()
  writer.pending_bytes -= chunk.bytes
  writer.active_bytes = Some(chunk.bytes)
  @js.Promise::from_async(() => {
    let result = write_input(writer.route.channel, writer.route.id, chunk)
    writer.active_bytes = None
    match result {
      // A writer the root has since retired keeps nothing to send.
      Ok(_) =>
        if self.writers.get(key) is Some(current) &&
          physical_equal(current, writer) {
          self.write_next(scheduler, dispatch, key, writer)
        }
      Err(failure) =>
        self.stop_direct(scheduler, dispatch, key, writer, failure)
    }
  })
  |> ignore
}

///|
/// Discard a direct writer's unsent tail and let the root state pause the tab.
/// Until the root projects a route again, the tab's input takes the root path.
fn TermHost::stop_direct(
  self : TermHost,
  scheduler : &@cmd.Scheduler,
  dispatch : @cmd.Emit[Msg],
  key : String,
  writer : DirectInput,
  failure : InputWriteFailure,
) -> Unit {
  writer.pending = []
  writer.pending_bytes = 0
  if self.writers.get(key) is Some(current) && physical_equal(current, writer) {
    self.writers.remove(key)
    self.input_routes.remove(key)
  }
  scheduler.add(dispatch(DirectInputFailed(key~, id=writer.route.id, failure~)))
}
