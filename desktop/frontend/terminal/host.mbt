// Imperative output/handle/input registry for the terminal panel. Each tab's
// xterm instance is mounted declaratively through `@xterm.view` (`ui/xterm`),
// which publishes its live `@xterm.Handle` via `on_attach` and revokes it via
// `on_detach`. High-frequency PTY output and running-tab keystrokes route
// directly through `term_host` without entering the Rabbita root update loop.

///|
/// The id of the keyed container the tab emulators render into.
const TerminalHostId = "terminal-host"

///|
/// The most output a `!` command hands the conversation, in characters. The
/// tail is kept: a long build's verdict is at its end.
const CommandOutputMaxChars : Int32 = 12000

///|
/// Per-tab direct-write route for running shells whose pre-open state queue is
/// idle. Keeps one-in-flight write ordering, 64 KiB text coalescing, binary
/// framing, and 4 MiB / 4096-chunk backpressure completely off the Rabbita
/// update loop, only dispatching `InputPaused` on write failure or overflow.
priv struct DirectInputRoute {
  channel : Connection
  id : String
  mut accepting : Bool
  mut queue : InputQueue
}

///|
priv struct TermHost {
  handles : Map[String, @xterm.Handle]
  /// Projected terminal state used by the imperative output path. Refreshed
  /// only after terminal lifecycle transitions; raw output reads it without
  /// publishing a Rabbita message.
  mut owners : Map[(Connection, String), String]
  mut opening_channels : Array[Connection]
  /// Running tabs eligible for zero-update direct keystroke writes, keyed by
  /// tab key. Preserved in-place across unrelated route refreshes so an
  /// in-flight write stays fenced by its exact `(channel, id)` identity.
  direct_inputs : Map[String, DirectInputRoute]
  /// Latest accepted focus request, used to fence update-issued `after_render`
  /// focus commands that were superseded before the frame painted.
  mut active_focus : FocusRequest?
  /// Output that arrived before `terminal_open` identified its tab:
  /// `(sequence, base64_data)`.
  pending : Map[(Connection, String), Array[(Int32, String)]]
}

///|
let term_host : TermHost = {
  handles: Map([]),
  owners: Map([]),
  opening_channels: [],
  direct_inputs: Map([]),
  active_focus: None,
  pending: Map([]),
}

///|
fn TermHost::attach(
  self : TermHost,
  key : String,
  handle : @xterm.Handle,
) -> Unit {
  self.handles[key] = handle
}

///|
fn TermHost::detach(
  self : TermHost,
  key : String,
  handle : @xterm.Handle,
) -> Unit {
  if self.handles.get(key) is Some(current) && physical_equal(current, handle) {
    self.handles.remove(key)
  }
}

///|
/// Request same-frame focus handoff for an already-attached tab after the
/// frame's DOM patch applies declarative visibility. If the tab has not
/// mounted yet, its `on_mount` consumes the same targeted `focus_seq`.
fn focus_tab(key : String, seq : Int32) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      guard term_host.active_focus == Some({ key, seq, }) else { return }
      if term_host.handles.get(key) is Some(handle) {
        handle.focus(seq~)
      }
    },
    kind=@cmd.after_render,
  )
}

///|
fn send_direct_write(
  host : TermHost,
  key : String,
  route : DirectInputRoute,
  batch : InputBatch,
  dispatch : @cmd.Emit[Msg],
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let result = write_terminal_input(route.channel, route.id, batch.chunk)
      host.settle_direct_input(
        key,
        route,
        batch.token,
        result,
        cmd => scheduler.add(cmd),
        dispatch,
      )
    })
    |> ignore
  })
}

///|
fn TermHost::pump_direct_input(
  self : TermHost,
  key : String,
  route : DirectInputRoute,
  send : (@cmd.Cmd) -> Unit,
  dispatch : @cmd.Emit[Msg],
  write_cmd? : (TermHost, String, DirectInputRoute, InputBatch, @cmd.Emit[Msg]) -> @cmd.Cmd,
) -> Unit {
  guard route.queue.take_next_batch() is Some((batch, next_queue)) else {
    return
  }
  route.queue = next_queue
  let build = write_cmd.unwrap_or(send_direct_write)
  send(build(self, key, route, batch, dispatch))
}

///|
fn TermHost::settle_direct_input(
  self : TermHost,
  key : String,
  route : DirectInputRoute,
  token : String,
  result : Result[Unit, InputWriteFailure],
  send : (@cmd.Cmd) -> Unit,
  dispatch : @cmd.Emit[Msg],
  write_cmd? : (TermHost, String, DirectInputRoute, InputBatch, @cmd.Emit[Msg]) -> @cmd.Cmd,
) -> Unit {
  guard self.direct_inputs.get(key) is Some(current) &&
    physical_equal(current, route) &&
    route.queue.active is Some(active) &&
    active.token == token else {
    return
  }
  route.queue = { ..route.queue, active: None, }
  match result {
    Ok(_) =>
      if route.queue.failure is None {
        self.pump_direct_input(key, route, send, dispatch, write_cmd?)
      }
    Err(ConnectionLost) => {
      route.queue = {
        pending: [],
        pending_bytes: 0,
        active: None,
        failure: Some(Reconnecting),
      }
      route.accepting = false
      send(dispatch(InputPaused(key~, id=route.id, failure=ConnectionLost)))
    }
    Err(failure) =>
      if route.queue.failure is None {
        route.queue = {
          pending: [],
          pending_bytes: 0,
          active: None,
          failure: Some(
            Failed(
              pause_input_reason(failure).unwrap_or(InputBufferLimitMessage),
            ),
          ),
        }
        route.accepting = false
        send(dispatch(InputPaused(key~, id=route.id, failure~)))
      }
  }
}

///|
/// Route one keystroke or binary sequence directly through `term_host` when
/// `key` owns an idle running PTY, bypassing the Rabbita update loop entirely.
/// Falls back to `UserInput` / `BinaryInput` while opening, draining pre-open
/// input, or clearing an interrupted-channel notice.
fn TermHost::dispatch_user_input(
  self : TermHost,
  key : String,
  data : String,
  binary~ : Bool,
  send : (@cmd.Cmd) -> Unit,
  dispatch : @cmd.Emit[Msg],
  write_cmd? : (TermHost, String, DirectInputRoute, InputBatch, @cmd.Emit[Msg]) -> @cmd.Cmd,
) -> Unit {
  guard !data.is_empty() else { return }
  match self.direct_inputs.get(key) {
    Some(route) if route.accepting => {
      guard route.queue.failure is None else { return }
      match route.queue.enqueue(data, binary~) {
        Err(failure) => {
          route.queue = {
            pending: [],
            pending_bytes: 0,
            active: route.queue.active,
            failure: Some(Failed(InputBufferLimitMessage)),
          }
          route.accepting = false
          send(dispatch(InputPaused(key~, id=route.id, failure~)))
        }
        Ok(next_queue) => {
          route.queue = next_queue
          self.pump_direct_input(key, route, send, dispatch, write_cmd?)
        }
      }
    }
    _ =>
      send(
        dispatch(
          if binary {
            BinaryInput(key~, data~)
          } else {
            UserInput(key~, data~)
          },
        ),
      )
  }
}

///|
/// Project the session bindings and direct-input eligibility into `term_host`.
/// This command runs after terminal reconciliation, so `owners`,
/// `opening_channels`, and `direct_inputs` always describe the same accepted
/// `State` without making raw output or interactive keystrokes enter the root
/// update loop.
fn State::sync_host_routes(self : State, ctx : Ctx) -> @cmd.Cmd {
  let owners : Map[(Connection, String), String] = Map([])
  let opening_channels : Array[Connection] = []
  let checkout_ready = ctx.placement is Some(placement) && placement.is_ready()
  let desired_direct : Map[String, (Connection, String, Bool)] = Map([])
  for tab in self.tabs {
    match tab.id {
      Some(id) => {
        let channel = tab.workspace.channel()
        owners[(channel, id)] = tab.key
        if tab.status is TabRunning && tab.input.failure is None {
          // Match `UserInput`'s `checkout_ready` guard without filtering by
          // `active_group`: a hidden terminal can emit terminal responses (such
          // as `ESC[6n]` cursor-position replies) via `onData` after a
          // workspace switch, and they must stay strictly FIFO behind any
          // in-flight direct write instead of starting a concurrent state queue.
          let accepting = checkout_ready &&
            !self.interrupted_channels.contains(channel) &&
            tab.input.active is None &&
            tab.input.pending.is_empty()
          desired_direct[tab.key] = (channel, id, accepting)
        }
      }
      None if tab.status is TabOpening(requested=true) => {
        let channel = tab.workspace.channel()
        if !opening_channels.contains(channel) {
          opening_channels.push(channel)
        }
      }
      None => ()
    }
  }
  let active_focus = self.focus
  @cmd.custom_cmd(scheduler => {
    term_host.owners = owners
    term_host.opening_channels = opening_channels
    term_host.active_focus = active_focus
    term_host.direct_inputs.retain((key, route) => {
      match desired_direct.get(key) {
        Some((channel, id, _)) => route.channel == channel && route.id == id
        None => false
      }
    })
    for key, spec in desired_direct {
      let (channel, id, accepting) = spec
      match term_host.direct_inputs.get(key) {
        Some(existing) if existing.channel == channel && existing.id == id =>
          existing.accepting = accepting && existing.queue.failure is None
        _ =>
          term_host.direct_inputs[key] = {
            channel,
            id,
            accepting,
            queue: InputQueue::empty(),
          }
      }
    }
    let stale : Array[(Connection, String)] = []
    for owner, _ in term_host.pending {
      if !opening_channels.contains(owner.0) {
        stale.push(owner)
      }
    }
    for owner in stale {
      if term_host.pending.get(owner) is Some(chunks) {
        term_host.pending.remove(owner)
        for chunk in chunks {
          scheduler.add(
            TerminalAck::{ channel: owner.0, id: owner.1, sequence: chunk.0, }.send(),
          )
        }
      }
    }
  })
}

///|
/// Write one accepted chunk to a specific emulator and acknowledge it after
/// xterm renders it. A missing emulator still consumes the chunk: retaining
/// its acknowledgement would stall every later chunk in the host window.
fn TermHost::write_now(
  self : TermHost,
  scheduler : &@cmd.Scheduler,
  channel : Connection,
  key : String,
  id : String,
  sequence : Int32,
  data : String,
) -> Unit {
  guard self.handles.get(key) is Some(handle) else {
    scheduler.add(TerminalAck::{ channel, id, sequence, }.send())
    return
  }
  handle.write_base64(data, on_done=() => {
    scheduler.add(TerminalAck::{ channel, id, sequence, }.send())
  })
}

///|
fn TermHost::write_to_tab(
  self : TermHost,
  channel : Connection,
  key : String,
  id : String,
  sequence : Int32,
  data : String,
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    self.write_now(scheduler, channel, key, id, sequence, data)
  })
}

///|
/// Decode one base64 output chunk into its emulator and acknowledge it after
/// xterm renders it. Output that races `terminal_open` is buffered while that
/// channel has an opening tab; an unrelated/stale session is acknowledged and
/// dropped so it cannot consume the host's flow-control window.
pub fn output(
  channel : Connection,
  id : String,
  sequence : Int32,
  data : String,
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    match term_host.owners.get((channel, id)) {
      Some(key) =>
        scheduler.add(term_host.write_to_tab(channel, key, id, sequence, data))
      None =>
        if term_host.opening_channels.contains(channel) {
          let chunks = term_host.pending.get((channel, id)).unwrap_or([])
          chunks.push((sequence, data))
          term_host.pending[(channel, id)] = chunks
        } else {
          scheduler.add(TerminalAck::{ channel, id, sequence, }.send())
        }
    }
  })
}

///|
/// Flush chunks buffered for `id` into the tab that just claimed it. Every
/// flushed chunk goes through the normal write path, so each one is
/// acknowledged as it renders. The writes are queued in the emulator by the
/// time this command returns, so a command tab's report issued right behind
/// it reads a screen that includes them.
fn flush_pending(channel : Connection, key : String, id : String) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    guard term_host.pending.get((channel, id)) is Some(chunks) else { return }
    term_host.pending.remove((channel, id))
    for chunk in chunks {
      // The accepted Opened transition supplies the key directly; its route
      // projection is scheduled by reconciliation immediately afterward.
      term_host.write_now(scheduler, channel, key, id, chunk.0, chunk.1)
    }
  })
}

///|
/// Drop any buffer for a session that ended unclaimed, acknowledging the
/// bytes so the host's window is released before the session's teardown.
fn drop_pending(channel : Connection, id : String) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    guard term_host.pending.get((channel, id)) is Some(chunks) else { return }
    term_host.pending.remove((channel, id))
    for chunk in chunks {
      scheduler.add(TerminalAck::{ channel, id, sequence: chunk.0, }.send())
    }
  })
}

///|
/// Forget pre-open output and direct-input routes owned by a dead WebSocket.
/// Its host-side PTYs and flow-control window disappeared with that connection,
/// so these chunks need neither rendering nor acknowledgement on the
/// replacement connection.
fn TermHost::clear_pending(self : TermHost, channel : Connection) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => {
    term_host.owners.retain((owner, _) => owner.0 != channel)
    term_host.opening_channels = term_host.opening_channels.filter(existing => {
      existing != channel
    })
    term_host.direct_inputs.retain((_, route) => route.channel != channel)
    self.pending.retain((owner, _) => owner.0 != channel)
  })
}

///|
/// Report a command tab's result to the main frontend: `CommandFinished` with
/// the text its emulator shows, once the emulator has rendered everything the
/// PTY sent. Runs in the immediate command phase so that when batched ahead of
/// tab removal (`TabClosed` / `disconnect` / `retire_missing_session`), the
/// snapshot fence is registered on the live `@xterm.Handle` before `assoc_by`
/// unmounts the widget, letting `ui/xterm` drain the snapshot before disposal.
fn report_command(
  dispatch : @cmd.Emit[Msg],
  key : String,
  shell : String,
  exit_code : Int32?,
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    guard term_host.handles.get(key) is Some(handle) else {
      scheduler.add(
        dispatch(
          CommandFinished(shell~, exit_code~, output="", truncated=false),
        ),
      )
      return
    }
    scheduler.add(
      handle.snapshot_text(max_chars=CommandOutputMaxChars, on_done=snapshot => {
        let (output, truncated) = match snapshot {
          Some(captured) => (captured.text, captured.truncated)
          // Snapshot submission or extraction failed on a mounted terminal:
          // never present lost output as a known-complete empty screen.
          None => ("", true)
        }
        dispatch(CommandFinished(shell~, exit_code~, output~, truncated~))
      }),
    )
  })
}
