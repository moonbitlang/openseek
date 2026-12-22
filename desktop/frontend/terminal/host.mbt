// Imperative xterm handle registry for the terminal panel. Each tab's xterm
// instance is mounted declaratively through `@xterm.view` (`ui/xterm`), which
// publishes its live `@xterm.Handle` via `on_attach` and revokes it via
// `on_detach`. High-frequency PTY output, ACK flow control, and running-tab
// keystrokes route directly through `@pty.Router` without entering the Rabbita
// root update loop.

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
  /// Latest accepted focus request, used to fence update-issued `after_render`
  /// focus commands that were superseded before the frame painted.
  mut active_focus : FocusRequest?
  /// Headless PTY router owning session output routing, pre-open buffering,
  /// one-shot ACK fencing, and zero-update input writers.
  pty : @pty.Router
}

///|
let term_host : TermHost = {
  handles: Map([]),
  active_focus: None,
  pty: @pty.router,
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
/// Write one base64 chunk to a mounted emulator and invoke its one-shot ACK
/// callback after xterm renders it. A missing emulator invokes `ack`
/// immediately so the host's flow-control window is never stalled.
fn TermHost::write_to_handle(
  self : TermHost,
  key : String,
  data : String,
  ack : () -> Unit,
) -> Unit {
  match self.handles.get(key) {
    Some(handle) => handle.write_base64(data, on_done=ack)
    None => ack()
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
/// Route one keystroke or binary sequence directly through `@pty.Router` when
/// `key` owns a live running PTY, bypassing the Rabbita update loop entirely.
/// Falls back to `UserInput` / `BinaryInput` while opening, draining pre-open
/// input, or clearing an interrupted-channel notice.
fn TermHost::dispatch_user_input(
  self : TermHost,
  key : String,
  data : String,
  binary~ : Bool,
  send : (@cmd.Cmd) -> Unit,
  dispatch : @cmd.Emit[Msg],
) -> Unit {
  let handled = self.pty.try_dispatch_input(key~, data~, binary~, send~, on_paused=(
    paused_key,
    id,
    failure,
  ) => dispatch(InputPaused(key=paused_key, id~, failure~)))
  if !handled {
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
/// Project the session bindings and input-writer eligibility into `term_host`
/// and `@pty.Router`. Runs after terminal reconciliation so routes always
/// describe the accepted `State` without sending raw output or interactive
/// keystrokes through the root update loop.
fn State::sync_host_routes(self : State, ctx : Ctx) -> @cmd.Cmd {
  let sessions : Map[
    (Connection, @pty.TransportId?, String),
    (String, (String, () -> Unit) -> Unit),
  ] = Map([])
  let opening_channels : Array[Connection] = []
  let checkout_ready = ctx.placement is Some(placement) && placement.is_ready()
  let input_writers : Map[String, @pty.InputWriterSpec] = Map([])
  for tab in self.tabs {
    match tab.id {
      Some(id) => {
        let channel = tab.workspace.channel()
        let key = tab.key
        sessions[(channel, tab.transport, id)] = (
          key,
          (data, ack) => term_host.write_to_handle(key, data, ack),
        )
        if tab.status is TabRunning && tab.input.failure() is None {
          // Match `UserInput`'s `checkout_ready` guard without filtering by
          // `active_group`: a hidden terminal can emit terminal responses (such
          // as `ESC[6n]` cursor-position replies) via `onData` after a
          // workspace switch, and they must stay strictly FIFO behind any
          // in-flight direct write instead of starting a concurrent state queue.
          let accepting = checkout_ready &&
            !self.interrupted_channels.contains(channel) &&
            tab.input.is_idle()
          input_writers[tab.key] = {
            connection: channel,
            transport: tab.transport,
            id,
            accepting,
          }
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
  @cmd.custom_cmd(_ => {
    term_host.active_focus = active_focus
    term_host.pty.sync_routes(sessions~, opening_channels~, input_writers~)
  })
}

///|
/// Flush chunks buffered for `(channel, transport, id)` into the tab that just
/// claimed it. The writes are queued in the emulator synchronously before this
/// command returns, so a command tab's snapshot issued right behind it reads a
/// screen including them.
fn flush_pending(
  channel : Connection,
  transport : @pty.TransportId?,
  key : String,
  id : String,
) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => {
    term_host.pty.complete_opening(opening_id=key)
    term_host.pty.flush_pending(connection=channel, transport?, id~, on_output=(
      data,
      ack,
    ) => term_host.write_to_handle(key, data, ack))
  })
}

///|
/// Drop any buffer for a session that ended unclaimed, acknowledging the
/// bytes so the host's window is released before the session's teardown.
fn drop_pending(
  channel : Connection,
  transport : @pty.TransportId?,
  id : String,
) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => {
    term_host.pty.drop_pending(connection=channel, transport?, id~)
  })
}

///|
/// Forget pre-open output and input writers owned by a dead connection.
fn TermHost::clear_pending(self : TermHost, channel : Connection) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => self.pty.disconnect(channel))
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
