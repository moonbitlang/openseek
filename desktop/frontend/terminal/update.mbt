// The panel's update loop. Two deliberate properties:
//
// Shells OUTLIVE conversation switches. Their running jobs, history, and
// working directories are the user's work, so nothing here retires a
// session because the active conversation changed — switching devices or
// workspaces only changes which tab group the panel shows, and each group's
// shells keep running (and rendering into their hidden emulators) meanwhile.
//
// A tab never migrates: it is bound at creation to the conversation and
// workspace it was opened for, and a restart after its shell exits reuses
// that binding. Sessions end when their child exits, when the user closes
// the tab or restarts it, or when its owning connection disconnects (the host
// tears that connection's task group down).
//
// A command tab runs one `!` command from the composer instead of a shell.
// It is an ordinary session in every other respect — the user can watch it,
// type into it, and interrupt it with Ctrl+C — but it never opens the panel
// by itself, and it retires once its result is reported. Every way it can
// end reports that result exactly once (`CommandFinished`), so the
// conversation waiting on the output is never left waiting.

///|
/// The display label for the active conversation's workspace: the project
/// directory's name, or "scratch" for a conversation without one.
fn workspace_label(ctx : Ctx) -> String {
  guard ctx.placement is Some(placement) &&
    placement.project_root() is Some(project) else {
    return "scratch"
  }
  @resource.label(project)
}

///|
fn State::request_focus(self : State, key : String) -> (@cmd.Cmd, State) {
  let seq = self.next_focus_seq + 1
  (
    focus_tab(key, seq),
    { ..self, focus: Some({ key, seq, }), next_focus_seq: seq, },
  )
}

///|
fn State::clear_focus_if(self : State, predicate : (String) -> Bool) -> State {
  match self.focus {
    Some(req) if predicate(req.key) => { ..self, focus: None, }
    _ => self
  }
}

///|
/// Drop early-exit tombstones for channels that no longer have any outstanding
/// `terminal.open` request (`TabOpening(requested=true)`).
fn State::prune_early_exits(self : State) -> State {
  guard !self.exited_before_open.is_empty() else { return self }
  let filtered = self.exited_before_open.filter(exited => {
    self.tabs.any(tab => {
      tab.workspace.channel() == exited.0 &&
      tab.status is TabOpening(requested=true)
    })
  })
  if filtered.length() == self.exited_before_open.length() {
    self
  } else {
    { ..self, exited_before_open: filtered, }
  }
}

///|
/// Create a tab bound to the active conversation's workspace. Its `@xterm.view`
/// mounts declaratively via `assoc_by` and reports `EmulatorReady`, which
/// spawns the backing PTY session.
fn open_new_tab(
  state : State,
  ctx : Ctx,
  command? : TabCommand,
  on_screen~ : Bool = true,
) -> (@cmd.Cmd, State) {
  guard workspace_key(ctx) is Some(group) else { return (@cmd.none, state) }
  let key = @uuid.mint()
  let tab : Tab = {
    key,
    id: None,
    transport: None,
    workspace: group,
    workspace_label: workspace_label(ctx),
    session: ctx.session,
    workspace_path: ctx.placement.bind(placement => placement.project_root()),
    status: TabOpening(requested=false),
    size: None,
    opened_size: None,
    command,
    input: @pty.InputQueue::empty(),
  }
  let state = {
    ..state,
    tabs: state.tabs + [tab],
    cloud_failures: state.cloud_failures.filter(failed => {
      failed.0 != ctx.channel
    }),
    interrupted_channels: if ctx.channel is Cloud(..) {
      state.interrupted_channels.filter(connection => connection != ctx.channel)
    } else {
      state.interrupted_channels
    },
  }
  // A tab opened for a workspace that is not on screen joins its group
  // quietly: the display, remembered tab, and focus stay as they are.
  if on_screen {
    let state = { ..state, shown: Some(key), }.remember_active(group, key)
    if command is None {
      state.request_focus(key)
    } else {
      // Clear any unconsumed focus request from a previously displayed shell
      // so it cannot fire later when this command tab retires automatically.
      (@cmd.none, { ..state, focus: None, })
    }
  } else {
    (@cmd.none, state)
  }
}

///|
/// Run one `!` command in a new command tab of its conversation's workspace.
/// The panel's visibility is left as it is: the command runs whether or not
/// anyone is watching, and the user opens the terminal (or `RevealCommand`)
/// to see or interrupt it. Anything but `CommandStarted` ran nothing.
///
/// `input` describes the command's own conversation, which need not be the
/// one on screen: `on_screen` says whether it is. A command started for a
/// conversation the user has since left must not put its emulator over the
/// terminal they are looking at.
pub fn State::run_command(
  self : State,
  _dispatch : @cmd.Emit[Msg],
  input : Input,
  shell~ : String,
  command~ : String,
  on_screen~ : Bool,
) -> CommandStart {
  let ctx = input.ctx
  guard ctx.connected else { return CommandUnavailable }
  guard ctx.placement is Some(placement) else { return CommandUnresolved }
  guard placement.is_ready() && workspace_key(ctx) is Some(_) else {
    return CommandUnavailable
  }
  let (cmd, state) = open_new_tab(
    self,
    ctx,
    command={ shell, text: command, },
    on_screen~,
  )
  CommandStarted(cmd, state)
}

///|
/// Show a requested terminal after deferred workspace creation. A background
/// completion may allocate its tab without changing the foreground panel.
pub fn State::open_terminal(
  self : State,
  _dispatch : @cmd.Emit[Msg],
  input : Input,
  on_screen~ : Bool,
) -> (@cmd.Cmd, State) {
  let ctx = input.ctx
  guard ctx.connected && workspace_key(ctx) is Some(_) else {
    return (@cmd.none, self)
  }
  match self.active_tab(ctx) {
    Some(tab) =>
      if on_screen {
        { ..self, open: true, shown: Some(tab.key), }.request_focus(tab.key)
      } else {
        (@cmd.none, self)
      }
    None => {
      let (command, state) = open_new_tab(self, ctx, on_screen~)
      (command, { ..state, open: state.open || on_screen, })
    }
  }
}

///|
/// Whether a mounted tab is eligible to spawn its PTY now. A command tab was
/// bound to a ready checkout at creation and starts independently of whichever
/// conversation is currently displayed; an interactive shell starts only when
/// its own workspace is the ready active workspace on screen.
fn Tab::awaits_session(
  self : Tab,
  checkout_ready~ : Bool,
  active_group~ : WorkspaceKey?,
) -> Bool {
  guard self.status is TabOpening(requested=false) && self.id is None else {
    return false
  }
  match self.command {
    Some(_) => true
    None => checkout_ready && active_group == Some(self.workspace)
  }
}

///|
/// Transition a waiting tab into `TabOpening(requested=true)` and dispatch its
/// `terminal.open` request, recording the dimensions sent in the open call so
/// any subsequent pre-open resize can be replayed on `Opened`.
fn begin_open_session(
  dispatch : @cmd.Emit[Msg],
  state : State,
  tab : Tab,
  size : @xterm.Size,
) -> (@cmd.Cmd, State) {
  let key = tab.key
  let cmd = tab.workspace
    .channel()
    .open_session(
      opening_id=key,
      session=tab.session,
      workspace=tab.workspace_path,
      cols=size.cols,
      rows=size.rows,
      command?=tab.command.map(command => command.text),
      on_cloud_event=event => {
        match event {
          Output(connection~, transport~, id~, sequence~, data~) =>
            @pty.deliver_output(connection, transport~, id, sequence, data)
          Exited(connection~, id~, code~, ..) =>
            dispatch(SessionExited(channel=connection, id~, code~))
          Disconnected(connection~, authenticated~, reason~, ..) =>
            dispatch(CloudDisconnected(connection~, authenticated~, reason~))
        }
      },
      on_opened=(channel, transport, id) => {
        dispatch(Opened(channel~, transport~, key~, id~))
      },
      on_failed=failure => {
        let message = failure
          .detail()
          .unwrap_or(ui(English, ConnectionFailed(None)))
        dispatch(OpenFailed(key~, message~, uncertain=failure.is_uncertain()))
      },
    )
  (
    cmd,
    state.replace_tab({
      ..tab,
      status: TabOpening(requested=true),
      size: Some(size),
      opened_size: Some(size),
    }),
  )
}

///|
/// The report owed by a command tab that is torn down while its command may
/// still be running: the command did not exit on its own account, and the
/// result is what its emulator has been sent so far. `None` for a shell tab
/// and for a command tab that already reported.
fn Tab::abandoned(self : Tab, dispatch : @cmd.Emit[Msg]) -> @cmd.Cmd? {
  guard self.command is Some(command) &&
    self.status is (TabOpening(..) | TabRunning) else {
    return None
  }
  Some(report_command(dispatch, self.key, command.shell, None))
}

///|
/// Remove a tab from `State.tabs`; `assoc_by` unmounts its `@xterm.view` (with
/// `ui/xterm` draining any already-submitted snapshot before calling
/// `term.dispose()`). Emptying the visible group takes the panel with it: an
/// open panel over an empty group would immediately respawn a shell (see
/// `sync`), which must not happen when the user deliberately ended the last
/// one.
fn drop_tab(state : State, ctx : Ctx, key : String) -> State {
  let state = {
    ..state,
    tabs: state.tabs.filter(entry => entry.key != key),
    active: state.active.filter(entry => entry.1 != key),
  }.clear_focus_if(target => target == key)
  if state.open && state.visible_tabs(ctx).is_empty() {
    { ..state, open: false, shown: None, focus: None, }
  } else {
    state
  }
}

///|
fn focus_fallback_if_shown(
  state : State,
  ctx : Ctx,
  was_shown : Bool,
  cmds : Array[@cmd.Cmd],
) -> State {
  guard was_shown else { return state }
  let next_shown = if state.open {
    state.active_tab(ctx).map(fallback => fallback.key)
  } else {
    None
  }
  let state = { ..state, shown: next_shown, }
  match next_shown {
    Some(fallback) => {
      let (focus_cmd, focused) = state.request_focus(fallback)
      cmds.push(focus_cmd)
      focused
    }
    None => state
  }
}

///|
/// Remove a command tab that is going away by itself: its command reported,
/// or its session could not be opened. Nobody asked for the tab to go, so the
/// tab that takes its place on screen must not take the keyboard with it —
/// the user may be typing in the composer. `shown` is updated atomically here
/// so `sync` sees no workspace switch and does not request focus.
fn retire_command_tab(state : State, ctx : Ctx, key : String) -> State {
  let state = drop_tab(state, ctx, key)
  let shown = if state.open {
    state.active_tab(ctx).map(tab => tab.key)
  } else {
    None
  }
  { ..state, shown, }.prune_early_exits()
}

///|
/// Retire PTYs opened for a conversation whose bound checkout disappeared.
/// A shell may keep an OS handle to the deleted directory, so merely hiding
/// its emulator would let it reappear after Repair with a stale cwd. Tabs
/// belonging to other conversations in the same project remain alive.
fn State::retire_missing_session(
  self : State,
  dispatch : @cmd.Emit[Msg],
  ctx : Ctx,
) -> (Array[@cmd.Cmd], State) {
  let retired : Array[String] = []
  let commands : Array[@cmd.Cmd] = []
  for tab in self.tabs {
    if tab.workspace.channel() == ctx.channel && tab.session == ctx.session {
      retired.push(tab.key)
      if tab.abandoned(dispatch) is Some(report) {
        commands.push(report)
      }
      if tab.status is TabOpening(..) {
        commands.push(@pty.cancel_opening(opening_id=tab.key))
      }
      if tab.id is Some(id) {
        commands.push(ctx.channel.send_close(transport?=tab.transport, id~))
      }
    }
  }
  (
    commands,
    {
      ..self,
      tabs: self.tabs.filter(tab => !retired.contains(tab.key)),
      active: self.active.filter(entry => !retired.contains(entry.1)),
      shown: None,
    }
    .clear_focus_if(target => retired.contains(target))
    .prune_early_exits(),
  )
}

///|
pub fn State::handle(
  self : State,
  dispatch : @cmd.Emit[Msg],
  msg : Msg,
  input : Input,
) -> (@cmd.Cmd, State, Event?) {
  let event : Event? = match msg {
    LinkActivated(url~) => Some(LinkActivated(url~))
    InputFailed(message~) => Some(InputFailed(message~))
    CommandFinished(shell~, exit_code~, output~, truncated~) =>
      Some(CommandFinished(shell~, exit_code~, output~, truncated~))
    CommandNotStarted(shell~, message~) =>
      Some(CommandNotStarted(shell~, message~))
    _ => None
  }
  // Tab keys and terminal ids are UUIDs, so a delayed reply from a retired
  // connection cannot attach itself to a later tab or PTY.
  let (cmd, next) = update(dispatch, msg, self, input.ctx)
  (cmd, next, event)
}

///|
/// Apply one accepted terminal message. Root integration calls `State::handle`
/// so retired channel replies are fenced before entering this state machine.
fn update(
  dispatch : @cmd.Emit[Msg],
  msg : Msg,
  state : State,
  ctx : Ctx,
) -> (@cmd.Cmd, State) {
  let checkout_ready = ctx.placement is Some(placement) && placement.is_ready()
  match msg {
    CloudDisconnected(connection~, authenticated~, reason~) =>
      disconnect(
        dispatch,
        state,
        connection,
        never_started=!authenticated,
        reason~,
      )
    ToggleMaximized =>
      if state.open {
        (@cmd.none, { ..state, maximized: !state.maximized, })
      } else {
        (@cmd.none, state)
      }
    ToggleTerminal =>
      if state.open {
        // Hide only — every shell keeps running for the panel's return.
        (@cmd.none, { ..state, open: false, shown: None, focus: None, })
      } else if !checkout_ready {
        // An unresolved placement cannot safely choose a terminal group; a
        // missing checkout likewise has no directory in which to start one.
        (@cmd.none, state)
      } else {
        match state.active_tab(ctx) {
          // This workspace group already has shells; reveal and focus it.
          Some(tab) =>
            { ..state, open: true, shown: Some(tab.key), }.request_focus(
              tab.key,
            )
          // First open in this workspace: start its first shell.
          None if ctx.connected &&
            !(ctx.channel is Cloud(..) &&
            state.interrupted_channels.contains(ctx.channel)) => {
            let (cmd, state) = open_new_tab(state, ctx)
            (cmd, { ..state, open: true, })
          }
          // A remote socket can be between attempts. Keep the panel visible
          // with its disconnected status; `sync` starts a fresh PTY only
          // after this channel reports ready again. A disconnected Cloud
          // terminal stays ended until the user requests a new terminal.
          None => (@cmd.none, { ..state, open: true, })
        }
      }
    NewTerminal =>
      if checkout_ready && ctx.connected {
        open_new_tab(state, ctx)
      } else {
        (@cmd.none, state)
      }
    CloseActiveTerminal =>
      match state.active_tab(ctx) {
        Some(tab) if state.open =>
          update(dispatch, TabClosed(key=tab.key), state, ctx)
        _ => (@cmd.none, state)
      }
    TabSelected(key~) => {
      guard state.tab_by_key(key) is Some(tab) else {
        return (@cmd.none, state)
      }
      let state = state.remember_active(tab.workspace, key)
      if state.open {
        { ..state, shown: Some(key), }.request_focus(key)
      } else {
        (@cmd.none, state)
      }
    }
    TabClosed(key~) => {
      guard state.tab_by_key(key) is Some(tab) else {
        return (@cmd.none, state)
      }
      let was_shown = state.open && state.shown == Some(key)
      // A command tab reads its screen before `assoc_by` unmounts the widget;
      // `report_command` runs in the immediate drain so `ui/xterm` retains the
      // underlying terminal until the snapshot callback completes.
      let cmds : Array[@cmd.Cmd] = match tab.abandoned(dispatch) {
        Some(report) => [report]
        None => []
      }
      let state = drop_tab(state, ctx, key).prune_early_exits()
      if tab.status is TabOpening(..) {
        cmds.push(@pty.cancel_opening(opening_id=tab.key))
      }
      if tab.id is Some(id) {
        cmds.push(
          tab.workspace.channel().send_close(transport?=tab.transport, id~),
        )
      }
      let state = focus_fallback_if_shown(state, ctx, was_shown, cmds)
      (@cmd.batch(cmds), state)
    }
    EmulatorReady(key~, cols~, rows~) => {
      // Ready reports are idempotent; record the latest size and spawn the PTY
      // if this tab is eligible now. If a shell's checkout is unresolved right
      // now, `sync` replays `begin_open_session` once its workspace returns.
      guard state.tab_by_key(key) is Some(tab) else {
        return (@cmd.none, state)
      }
      let size : @xterm.Size = { cols, rows, }
      if tab.awaits_session(checkout_ready~, active_group=workspace_key(ctx)) {
        begin_open_session(dispatch, state, tab, size)
      } else {
        let resized = tab.size != Some(size)
        let state = state.replace_tab({ ..tab, size: Some(size), })
        if resized && tab.status is TabRunning && tab.id is Some(id) {
          (
            tab.workspace
            .channel()
            .send_resize(transport?=tab.transport, id~, cols~, rows~),
            state,
          )
        } else {
          (@cmd.none, state)
        }
      }
    }
    Opened(channel~, transport~, key~, id~) => {
      let early_exit = state.exited_before_open
        .iter()
        .find_first(exited => exited.0 == channel && exited.1 == id)
      if early_exit is Some((_, _, code)) {
        // `terminal_exit` can beat this reply. Only the reply identifies
        // which opening tab owned the id, so retire it now and never publish
        // a `TabRunning` state for a dead PTY.
        let state = {
          ..state,
          exited_before_open: state.exited_before_open.filter(exited => {
            !(exited.0 == channel && exited.1 == id)
          }),
        }
        guard state.tab_by_key(key) is Some(tab) &&
          tab.workspace.channel() == channel &&
          tab.status is TabOpening(requested=true) else {
          return (
            drop_pending(channel, transport, id),
            state.prune_early_exits(),
          )
        }
        match tab.command {
          // A quick command (`true`, `ls`) is exactly this race. Its output
          // was buffered under the id nobody owned yet: render it, then
          // report it like any other exit.
          Some(command) =>
            (
              @cmd.batch([
                flush_pending(channel, transport, key, id),
                report_command(dispatch, key, command.shell, exit_code_of(code)),
              ]),
              state
              .replace_tab({ ..tab, status: TabExited(code~), })
              .prune_early_exits(),
            )
          None => {
            let was_shown = state.open && state.shown == Some(key)
            let state = drop_tab(state, ctx, key).prune_early_exits()
            let cmds = [
              @cmd.custom_cmd(_ => {
                term_host.pty.complete_opening(opening_id=key)
              }),
              drop_pending(channel, transport, id),
            ]
            let state = focus_fallback_if_shown(state, ctx, was_shown, cmds)
            (@cmd.batch(cmds), state)
          }
        }
      } else if state.tab_by_key(key) is Some(tab) &&
        tab.workspace.channel() == channel &&
        tab.status is TabOpening(requested=true) {
        let (send, tab) = start_input(dispatch, {
          ..tab,
          id: Some(id),
          transport,
          status: TabRunning,
        })
        let cmds : Array[@cmd.Cmd] = [
          flush_pending(channel, transport, key, id),
        ]
        if tab.size is Some(latest) && tab.opened_size != Some(latest) {
          cmds.push(
            channel.send_resize(
              transport?,
              id~,
              cols=latest.cols,
              rows=latest.rows,
            ),
          )
        }
        cmds.push(send)
        (@cmd.batch(cmds), state.replace_tab(tab).prune_early_exits())
      } else {
        // The tab was closed while the open was in flight; the session
        // belongs to nobody, so retire it on the host connection that opened
        // it, even if another device is focused now.
        (
          @cmd.batch([
            channel.send_close(transport?, id~),
            drop_pending(channel, transport, id),
          ]),
          state.prune_early_exits(),
        )
      }
    }
    OpenFailed(key~, message~, uncertain~) =>
      match state.tab_by_key(key) {
        // Accept open/load failures only while the tab is still opening.
        Some({ command: Some(command), status: TabOpening(..), .. }) => {
          let state = retire_command_tab(state, ctx, key)
          if uncertain {
            // The open request may have reached the host (e.g. malformed reply):
            // never restore the draft as guaranteed-unstarted.
            (
              dispatch(
                CommandFinished(
                  shell=command.shell,
                  exit_code=None,
                  output="",
                  truncated=true,
                ),
              ),
              state,
            )
          } else {
            (dispatch(CommandNotStarted(shell=command.shell, message~)), state)
          }
        }
        Some({ status: TabOpening(..), .. } as tab) =>
          (
            @cmd.none,
            state
            .replace_tab({
              ..tab,
              status: TabFailed(message~),
              input: @pty.InputQueue::empty(),
            })
            .prune_early_exits(),
          )
        Some(_) | None => (@cmd.none, state)
      }
    UserInput(key~, data~) | BinaryInput(key~, data~) => {
      guard checkout_ready &&
        state.tab_by_key(key) is Some(tab) &&
        tab.status is (TabOpening(..) | TabRunning) else {
        return (@cmd.none, state)
      }
      let (cmd, tab) = queue_input(dispatch, tab, data, msg is BinaryInput(..))
      let state = if tab.status is TabRunning &&
        tab.input.failure() is None &&
        !data.is_empty() {
        {
          ..state,
          interrupted_channels: state.interrupted_channels.filter(channel => {
            channel != tab.workspace.channel()
          }),
        }
      } else {
        state
      }
      (cmd, state.replace_tab(tab))
    }
    InputSettled(key~, id~, token~, result~) =>
      finish_input(dispatch, state, key, id, token, result)
    InputPaused(key~, id~, failure~) => {
      guard state.tab_by_key(key) is Some(tab) && tab.id == Some(id) else {
        return (@cmd.none, state)
      }
      let (cmd, tab) = apply_input_failure(dispatch, tab, failure)
      (cmd, state.replace_tab(tab))
    }
    LinkActivated(url=_) | InputFailed(message=_) => (@cmd.none, state)
    ViewportResized(key~, cols~, rows~) => {
      guard state.tab_by_key(key) is Some(tab) else {
        return (@cmd.none, state)
      }
      let state = state.replace_tab({ ..tab, size: Some({ cols, rows, }), })
      if checkout_ready && tab.status is TabRunning && tab.id is Some(id) {
        (
          tab.workspace
          .channel()
          .send_resize(transport?=tab.transport, id~, cols~, rows~),
          state,
        )
      } else {
        (@cmd.none, state)
      }
    }
    // The command's result is with the conversation now, so its tab has
    // served: it retires like a shell tab whose shell exited. A tab already
    // torn down (closed, disconnected) is simply not found.
    CommandFinished(shell~, ..) =>
      match
        state.tabs
        .iter()
        .find_first(tab => {
          tab.command is Some(command) && command.shell == shell
        }) {
        Some(tab) => (@cmd.none, retire_command_tab(state, ctx, tab.key))
        None => (@cmd.none, state)
      }
    // Its tab was dropped where the open failed.
    CommandNotStarted(..) => (@cmd.none, state)
    RevealCommand(shell~) =>
      match
        state.tabs
        .iter()
        .find_first(tab => {
          tab.command is Some(command) && command.shell == shell
        }) {
        Some(tab) => {
          let state = {
            ..state.remember_active(tab.workspace, tab.key),
            open: true,
            shown: Some(tab.key),
          }
          state.request_focus(tab.key)
        }
        None => {
          // Open the panel without manufacturing a focus request for an
          // unrelated fallback terminal if the command already retired.
          let shown = state.active_tab(ctx).map(tab => tab.key)
          (@cmd.none, { ..state, open: true, shown, })
        }
      }
    SessionExited(channel~, id~, code~) =>
      match state.tab_by_id(channel, id) {
        // The command ended, on its own or interrupted. The tab stays, with
        // its session id spent, until the report has read its screen.
        Some({ command: Some(command), .. } as tab) =>
          (
            report_command(dispatch, tab.key, command.shell, exit_code_of(code)),
            state.replace_tab({ ..tab, id: None, status: TabExited(code~), }),
          )
        // The shell ended (Ctrl+D, `exit`, or a crash): its tab retires,
        // and the visible group's last tab takes the panel with it.
        Some(tab) => {
          let was_shown = state.open && state.shown == Some(tab.key)
          let state = drop_tab(state, ctx, tab.key).prune_early_exits()
          let cmds : Array[@cmd.Cmd] = []
          let state = focus_fallback_if_shown(state, ctx, was_shown, cmds)
          (@cmd.batch(cmds), state)
        }
        None =>
          if state.tabs.any(tab => {
              tab.workspace.channel() == channel &&
              tab.status is TabOpening(requested=true)
            }) {
            // A command tab may be the one opening: keep the output buffered
            // for it until the reply says whose session this was.
            let commands_opening = state.tabs.any(tab => {
              tab.workspace.channel() == channel &&
              tab.status is TabOpening(requested=true) &&
              tab.command is Some(_)
            })
            (
              if commands_opening {
                @cmd.none
              } else {
                drop_pending(channel, None, id)
              },
              if state.exited_before_open.any(exited => {
                  exited.0 == channel && exited.1 == id
                }) {
                state
              } else {
                {
                  ..state,
                  exited_before_open: state.exited_before_open +
                  [(channel, id, code)],
                }
              },
            )
          } else {
            (drop_pending(channel, None, id), state)
          }
      }
  }
}

///|
/// Retire all tabs owned by one dead connection. The host tears down that
/// connection's PTYs before the browser dials again; UUID identities make
/// delayed lifecycle messages unable to match replacement tabs.
fn disconnect(
  dispatch : @cmd.Emit[Msg],
  state : State,
  channel : Connection,
  never_started~ : Bool = false,
  reason~ : String? = None,
) -> (@cmd.Cmd, State) {
  let commands : Array[@cmd.Cmd] = [term_host.clear_pending(channel)]
  let retired_keys : Array[String] = []
  for tab in state.tabs {
    if tab.workspace.channel() == channel {
      retired_keys.push(tab.key)
      if never_started && tab.command is Some(command) {
        commands.push(
          dispatch(
            CommandNotStarted(
              shell=command.shell,
              message=reason.unwrap_or(ui(English, ConnectionFailed(None))),
            ),
          ),
        )
      } else if tab.abandoned(dispatch) is Some(report) {
        commands.push(report)
      }
    }
  }
  let shown = match state.shown {
    Some(key) if retired_keys.contains(key) => None
    shown => shown
  }
  (
    @cmd.batch(commands),
    {
      ..state,
      cloud_failures: if never_started && !retired_keys.is_empty() {
        [
          ..state.cloud_failures.filter(failed => failed.0 != channel),
          (channel, reason),
        ]
      } else {
        state.cloud_failures
      },
      interrupted_channels: if !retired_keys.is_empty() &&
        !state.interrupted_channels.contains(channel) {
        state.interrupted_channels + [channel]
      } else {
        state.interrupted_channels
      },
      tabs: state.tabs.filter(tab => tab.workspace.channel() != channel),
      active: state.active.filter(entry => entry.0.channel() != channel),
      shown,
      exited_before_open: state.exited_before_open.filter(owner => {
        owner.0 != channel
      }),
    }.clear_focus_if(target => retired_keys.contains(target)),
  )
}

///|
/// A session's exit code as a command result. The PTY reports a negative
/// code for a child that did not exit by itself (killed with the session, or
/// by a signal the platform does not translate), which is not a code the
/// command chose.
fn exit_code_of(code : Int32) -> Int32? {
  if code < 0 {
    None
  } else {
    Some(code)
  }
}

///|
/// Reconcile the terminal state with the active conversation after every
/// message (the main package calls this like `@fileeditor.sync`). A
/// conversation switch produces no terminal message, yet it changes which
/// workspace group belongs on screen; with the panel open, landing in a
/// workspace that has no shell yet starts its first one, and returning to a
/// workspace with a parked ready emulator replays `terminal.open`.
fn sync(
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
) -> (State, @cmd.Cmd) {
  let state = state.prune_early_exits()
  if ctx.placement is None {
    // Preserve existing groups, but reveal none of them while this
    // conversation's group is unknown. A later placement reply can then
    // select or create the correct group without migrating any tab.
    return ({ ..state, shown: None, }, @cmd.none)
  }
  if ctx.placement is Some(@interop.MissingWorktree(..)) {
    let (commands, state) = state.retire_missing_session(dispatch, ctx)
    return (state, @cmd.batch(commands))
  }
  let commands : Array[@cmd.Cmd] = []
  let mut state = state
  let checkout_ready = ctx.placement is Some(placement) && placement.is_ready()
  let active_group = workspace_key(ctx)
  // Replay `terminal.open` for any tab whose emulator reported dimensions
  // while its workspace was not ready (or a command tab still waiting).
  for tab in state.tabs {
    guard tab.size is Some(size) &&
      tab.awaits_session(checkout_ready~, active_group~) else {
      continue
    }
    let (open_cmd, next_state) = begin_open_session(dispatch, state, tab, size)
    commands.push(open_cmd)
    state = next_state
  }
  if state.open &&
    ctx.connected &&
    state.visible_tabs(ctx).is_empty() &&
    !(ctx.channel is Cloud(..) &&
    state.interrupted_channels.contains(ctx.channel)) {
    let (cmd, next_state) = open_new_tab(state, ctx)
    commands.push(cmd)
    return (next_state, @cmd.batch(commands))
  }
  let desired = if state.open {
    state.active_tab(ctx).map(tab => tab.key)
  } else {
    None
  }
  if desired != state.shown {
    state = { ..state, shown: desired, }
    if desired is Some(key) {
      let (focus_cmd, focused) = state.request_focus(key)
      commands.push(focus_cmd)
      state = focused
    }
  }
  (state, @cmd.batch(commands))
}
