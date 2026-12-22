// Imperative output/handle registry for the terminal panel. Each tab's xterm
// instance is mounted declaratively through `@xterm.view` (`ui/xterm`), which
// publishes its live `@xterm.Handle` via `on_attach` and revokes it via
// `on_detach`. High-frequency PTY output routes directly through `term_host`
// without entering the Rabbita root update loop.

///|
/// The id of the keyed container the tab emulators render into.
const TerminalHostId = "terminal-host"

///|
/// The most output a `!` command hands the conversation, in characters. The
/// tail is kept: a long build's verdict is at its end.
const CommandOutputMaxChars : Int32 = 12000

///|
priv struct TermHost {
  handles : Map[String, @xterm.Handle]
  /// Root-owned terminal state projected into the imperative output path.
  /// The projection is refreshed only after terminal lifecycle transitions;
  /// raw output reads it without publishing a Rabbita message.
  mut owners : Map[(Connection, String), String]
  mut opening_channels : Array[Connection]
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
/// Project the root-owned session bindings into the high-frequency output
/// path. This command runs after terminal reconciliation, so `owners` and
/// `opening_channels` always describe the same accepted State without making
/// raw output enter the root update loop. When a live channel has no remaining
/// outstanding `terminal.open` request, any unclaimed buffered output for that
/// channel is released with acknowledgements.
fn State::sync_host_routes(self : State) -> @cmd.Cmd {
  let owners : Map[(Connection, String), String] = Map([])
  let opening_channels : Array[Connection] = []
  for tab in self.tabs {
    match tab.id {
      Some(id) => owners[(tab.workspace.channel(), id)] = tab.key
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
/// Forget pre-open output owned by a dead WebSocket. Its host-side PTYs and
/// flow-control window disappeared with that connection, so these chunks need
/// neither rendering nor acknowledgement on the replacement connection.
fn TermHost::clear_pending(self : TermHost, channel : Connection) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => {
    term_host.owners.retain((owner, _) => owner.0 != channel)
    term_host.opening_channels = term_host.opening_channels.filter(existing => {
      existing != channel
    })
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
