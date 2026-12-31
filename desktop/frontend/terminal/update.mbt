// The terminal component's update loop. Two deliberate properties:
//
// Shells OUTLIVE conversation switches. Their running jobs, history, and
// working directories are the user's work, so nothing here retires a
// session because the active conversation changed — switching devices or
// workspaces only changes which tab group the surface shows, and each group's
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
fn workspace_label(target : Target) -> String {
  guard target.placement is Some(placement) &&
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
/// `terminal.open` request (`Opening(..)`).
fn State::prune_early_exits(self : State) -> State {
  guard !self.exited_before_open.is_empty() else { return self }
  let filtered = self.exited_before_open.filter(exited => {
    self.tabs.any(tab => {
      tab.workspace.channel() == exited.connection && tab.phase is Opening(..)
    })
  })
  if filtered.length() == self.exited_before_open.length() {
    self
  } else {
    { ..self, exited_before_open: filtered, }
  }
}

///|
/// Create a tab bound to the target conversation's workspace. Its `@xterm.view`
/// mounts declaratively via `assoc_by` and reports `EmulatorReady`, which
/// spawns the backing PTY session.
fn open_new_tab(
  state : State,
  target : Target,
  command? : TabCommand,
  on_screen~ : Bool = true,
  panel_open~ : Bool = true,
  panel_op_seq? : Int32,
) -> (@cmd.Cmd, State) {
  guard workspace_key(target) is Some(group) else { return (@cmd.none, state) }
  let key = @uuid.mint()
  let tab : Tab = {
    key,
    workspace: group,
    workspace_label: workspace_label(target),
    session: target.session,
    workspace_path: target.placement.bind(placement => placement.workspace()),
    phase: Waiting,
    size: None,
    command,
    input_pause: None,
  }
  let state = {
    ..state,
    tabs: state.tabs + [tab],
    closing_panel: None,
    cloud_failures: state.cloud_failures.filter(failed => {
      failed.0 != target.channel
    }),
    interrupted_channels: if target.channel is Cloud(..) {
      state.interrupted_channels.filter(connection => {
        connection != target.channel
      })
    } else {
      state.interrupted_channels
    },
  }
  // A tab opened for a workspace that is not on screen joins its group
  // quietly: the display, remembered tab, and focus stay as they are.
  if on_screen {
    let state = state.remember_active(group, key)
    if !panel_open {
      (@cmd.none, state)
    } else {
      let last_open_seq = panel_op_seq.unwrap_or(state.last_open_seq)
      if command is None {
        { ..state, shown: Some(key), last_open_seq, }.request_focus(key)
      } else {
        // Clear any unconsumed focus request from a previously displayed shell
        // so it cannot fire later when this command tab retires automatically,
        // and record the observed panel sequence so a following `Sync` does
        // not treat a preceding workspace switch as an explicit panel reopen.
        (@cmd.none, { ..state, shown: Some(key), focus: None, last_open_seq, })
      }
    }
  } else {
    (@cmd.none, state)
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
  guard self.phase is Waiting else { return false }
  match self.command {
    Some(_) => true
    None => checkout_ready && active_group == Some(self.workspace)
  }
}

///|
/// Transition a waiting tab into `Opening(sent_size~)` and dispatch its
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
          Exited(connection~, transport~, id~, code~) =>
            dispatch(
              SessionExited(
                channel=connection,
                transport=Some(transport),
                id~,
                code~,
              ),
            )
          Disconnected(connection~, authenticated~, reason~, ..) =>
            dispatch(CloudDisconnected(connection~, authenticated~, reason~))
        }
      },
      on_opened=session => dispatch(Opened(key~, session~)),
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
      phase: Opening(sent_size=size),
      size: Some(size),
    }),
  )
}

///|
/// Report a command torn down before it exited on its own account.
/// Shell tabs and commands that already reported owe no further result.
fn Tab::abandoned(self : Tab, dispatch : @cmd.Emit[Msg]) -> @cmd.Cmd? {
  guard self.command is Some({ shell, .. }) else { return None }
  match self.phase {
    Opening(..) =>
      // Until Opened identifies the PTY, its output may be buffered in
      // the router even though this tab's screen is empty.
      Some(
        dispatch(
          CommandFinished(shell~, exit_code=None, output="", truncated=true),
        ),
      )
    Waiting | Running(_) =>
      Some(report_command(dispatch, self.key, shell, None))
    Failed(..) | Exited(..) => None
  }
}

///|
/// Commands needed to tear down one tab being explicitly closed or retired for
/// a missing checkout: report an abandoned command, cancel an in-flight open,
/// or close a live session.
fn Tab::teardown_cmds(self : Tab, dispatch : @cmd.Emit[Msg]) -> Array[@cmd.Cmd] {
  let cmds : Array[@cmd.Cmd] = []
  if self.abandoned(dispatch) is Some(report) {
    cmds.push(report)
  }
  match self.phase {
    Waiting | Opening(..) => cmds.push(@pty.cancel_opening(opening_id=self.key))
    Running(session) => cmds.push(session.send_close())
    Failed(..) | Exited(..) => ()
  }
  cmds
}

///|
fn State::is_closing_panel(self : State, input : SyncProps) -> Bool {
  match (self.closing_panel, workspace_key(input.target)) {
    (Some(closing), Some(group)) =>
      closing.group == group && closing.op_seq == input.panel_op_seq
    _ => false
  }
}

///|
/// Remove a tab from `State.tabs`; `assoc_by` unmounts its `@xterm.view` (with
/// `ui/xterm` draining any already-submitted snapshot before calling
/// `term.dispose()`). Emptying the visible group asks the root to close the
/// panel and records `closing_panel` so an intervening `Sync` cannot respawn
/// a replacement shell before root updates `panel.open`.
fn drop_tab(
  callbacks : Callbacks,
  state : State,
  input : SyncProps,
  key : String,
) -> (@cmd.Cmd, State) {
  let removed_group = state.tab_by_key(key).map(tab => tab.workspace)
  let state = {
    ..state,
    tabs: state.tabs.filter(entry => entry.key != key),
    active: state.active.filter(entry => entry.1 != key),
  }.clear_focus_if(target => target == key)
  if input.open &&
    workspace_key(input.target) is Some(group) &&
    removed_group == Some(group) &&
    state.visible_tabs(input.target).is_empty() {
    (
      (callbacks.on_panel_action)(CloseLastTab(op_seq=input.panel_op_seq)),
      {
        ..state,
        shown: None,
        focus: None,
        closing_panel: Some({ group, op_seq: input.panel_op_seq, }),
      },
    )
  } else {
    (@cmd.none, state)
  }
}

///|
fn focus_fallback_if_shown(
  state : State,
  input : SyncProps,
  was_shown : Bool,
  cmds : Array[@cmd.Cmd],
) -> State {
  guard was_shown else { return state }
  let next_shown = if input.open && !state.is_closing_panel(input) {
    state.active_tab(input.target).map(fallback => fallback.key)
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
fn retire_command_tab(
  callbacks : Callbacks,
  state : State,
  input : SyncProps,
  key : String,
) -> (@cmd.Cmd, State) {
  let was_shown = state.shown == Some(key)
  let removed_group = state.tab_by_key(key).map(tab => tab.workspace)
  let (close_cmd, state) = drop_tab(callbacks, state, input, key)
  // Retiring a background command must never overwrite `shown` or consume
  // `last_open_seq` for an unrelated pending panel open or workspace switch.
  if !was_shown {
    return (close_cmd, state.prune_early_exits())
  }
  // Only suppress fallback focus when the retiring command belonged to the
  // current workspace and no newer panel op is pending; otherwise clear
  // `shown` so the pending `SyncNow` hands focus to the new workspace/open.
  let active = input.open &&
    !state.is_closing_panel(input) &&
    removed_group == workspace_key(input.target) &&
    state.last_open_seq == input.panel_op_seq
  let shown = if active {
    state.active_tab(input.target).map(tab => tab.key)
  } else {
    None
  }
  (close_cmd, { ..state, shown, }.prune_early_exits())
}

///|
/// Apply the shared exit-retirement transition for both normal `SessionExited`
/// and early-exited `Opened` tabs. Any `pre_cmds` (such as `claim_opening` or
/// `discard_opening`) run synchronously before `report_command` or focus handoff.
fn finish_tab_exit(
  dispatch : @cmd.Emit[Msg],
  callbacks : Callbacks,
  state : State,
  input : SyncProps,
  tab : Tab,
  code~ : Int32,
  pre_cmds~ : Array[@cmd.Cmd] = [],
) -> (@cmd.Cmd, State) {
  match tab.command {
    Some(command) => {
      let cmds = pre_cmds +
        [report_command(dispatch, tab.key, command.shell, exit_code_of(code))]
      (
        @cmd.batch(cmds),
        state.replace_tab({ ..tab, phase: Exited(code~), }).prune_early_exits(),
      )
    }
    None => {
      let was_shown = input.open && state.shown == Some(tab.key)
      let (close_cmd, dropped) = drop_tab(callbacks, state, input, tab.key)
      let state = dropped.prune_early_exits()
      let cmds = pre_cmds.copy()
      cmds.push(close_cmd)
      let state = focus_fallback_if_shown(state, input, was_shown, cmds)
      (@cmd.batch(cmds), state)
    }
  }
}

///|
/// Retire PTYs opened for a conversation whose bound checkout disappeared.
/// A shell may keep an OS handle to the deleted directory, so merely hiding
/// its emulator would let it reappear after Repair with a stale cwd. Tabs
/// belonging to other conversations in the same project remain alive.
fn State::retire_session(
  self : State,
  dispatch : @cmd.Emit[Msg],
  channel : Connection,
  session : String,
) -> (Array[@cmd.Cmd], State) {
  let retired : Array[String] = []
  let commands : Array[@cmd.Cmd] = []
  for tab in self.tabs {
    if tab.workspace.channel() == channel && tab.session == session {
      // A Cloud inventory refresh is not a stop request. One-shot commands
      // retire on exit and keep recovery disabled while they run.
      if channel is Cloud(..) &&
        tab.command is Some(_) &&
        tab.phase is (Opening(..) | Running(_) | Exited(_)) {
        continue
      }
      retired.push(tab.key)
      for cmd in tab.teardown_cmds(dispatch) {
        commands.push(cmd)
      }
    }
  }
  guard !retired.is_empty() else { return ([], self) }
  let shown = match self.shown {
    Some(key) if retired.contains(key) => None
    other => other
  }
  (
    commands,
    {
      ..self,
      tabs: self.tabs.filter(tab => !retired.contains(tab.key)),
      active: self.active.filter(entry => !retired.contains(entry.1)),
      shown,
    }
    .clear_focus_if(target => retired.contains(target))
    .prune_early_exits(),
  )
}

///|
/// Retire every Cloud terminal connection owned by `(account, epoch)` when the
/// user signs out or switches accounts.
fn disconnect_cloud_account(
  dispatch : @cmd.Emit[Msg],
  state : State,
  account : String,
  epoch : Int32,
) -> (@cmd.Cmd, State) {
  let targets : Array[Connection] = []
  fn collect(connection : Connection) {
    if connection is Cloud(account=a, epoch=e, ..) &&
      a == account &&
      e == epoch &&
      !targets.contains(connection) {
      targets.push(connection)
    }
  }
  for tab in state.tabs {
    collect(tab.workspace.channel())
  }
  for failed in state.cloud_failures {
    collect(failed.0)
  }
  for interrupted in state.interrupted_channels {
    collect(interrupted)
  }
  guard !targets.is_empty() else { return (@cmd.none, state) }
  let cmds : Array[@cmd.Cmd] = []
  let mut next = state
  for connection in targets {
    let (cmd, updated) = disconnect(dispatch, next, connection)
    cmds.push(cmd)
    next = {
      ..updated,
      cloud_failures: updated.cloud_failures.filter(failed => {
        failed.0 != connection
      }),
      interrupted_channels: updated.interrupted_channels.filter(current => {
        current != connection
      }),
    }
  }
  (@cmd.batch(cmds), next)
}

///|
/// Apply one component message and refresh imperative `@pty.Router` + focus
/// routing so every internal state transition keeps the PTY router in sync.
fn step(
  dispatch : @cmd.Emit[Msg],
  callbacks : Callbacks,
  state : State,
  input : SyncProps,
  msg : Msg,
) -> (State, @cmd.Cmd) {
  let (cmd, next) = update(dispatch, callbacks, msg, state, input)
  let route_cmd = next.sync_host_routes(dispatch, input.target)
  (next, @cmd.batch([cmd, route_cmd]))
}

///|
/// Apply one accepted terminal message inside the independent component.
fn update(
  dispatch : @cmd.Emit[Msg],
  callbacks : Callbacks,
  msg : Msg,
  state : State,
  input : SyncProps,
) -> (@cmd.Cmd, State) {
  let active_target = input.target
  let checkout_ready = active_target.placement is Some(placement) &&
    placement.is_ready()
  match msg {
    External(command) =>
      match command.kind {
        SyncNow => {
          let (next, cmd) = sync(dispatch, state, input)
          (cmd, next)
        }
        RunCommand(target~, shell~, command=text, on_screen~) =>
          match target.readiness() {
            Ready => {
              let is_foreground = on_screen &&
                target.channel == active_target.channel &&
                target.session == active_target.session &&
                workspace_key(target) == workspace_key(active_target)
              open_new_tab(
                state,
                target,
                command={ shell, text, },
                on_screen=is_foreground,
                panel_open=input.open,
                panel_op_seq=input.panel_op_seq,
              )
            }
            Unresolved | Unavailable =>
              (
                (callbacks.on_command_not_started)(
                  shell,
                  ui(English, ConnectionFailed(None)),
                ),
                state,
              )
          }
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
                shown: Some(tab.key),
                closing_panel: None,
                last_open_seq: input.panel_op_seq,
              }
              state.request_focus(tab.key)
            }
            None => {
              // Reveal without manufacturing a focus request for an unrelated
              // fallback terminal if the command already retired.
              let shown = state.active_tab(active_target).map(tab => tab.key)
              (
                @cmd.none,
                {
                  ..state,
                  shown,
                  closing_panel: None,
                  last_open_seq: input.panel_op_seq,
                },
              )
            }
          }
        CloseActive =>
          match state.active_tab(active_target) {
            Some(tab) if input.open =>
              update(dispatch, callbacks, TabClosed(key=tab.key), state, input)
            _ => (@cmd.none, state)
          }
        SessionExited(channel~, id~, code~) =>
          update(
            dispatch,
            callbacks,
            SessionExited(channel~, transport=None, id~, code~),
            state,
            input,
          )
        DisconnectHost(channel~) => disconnect(dispatch, state, Host(channel))
        DisconnectCloudAccount(account~, epoch~) =>
          disconnect_cloud_account(dispatch, state, account, epoch)
        RetireSession(channel~, session~) => {
          let (cmds, next) = state.retire_session(dispatch, channel, session)
          (@cmd.batch(cmds), next)
        }
      }
    CloudDisconnected(connection~, authenticated~, reason~) =>
      disconnect(
        dispatch,
        state,
        connection,
        never_started=!authenticated,
        reason~,
      )
    NewTerminal =>
      if checkout_ready && active_target.connected {
        open_new_tab(
          state,
          active_target,
          panel_open=input.open,
          panel_op_seq=input.panel_op_seq,
        )
      } else {
        (@cmd.none, state)
      }
    TabSelected(key~) => {
      guard state.tab_by_key(key) is Some(tab) else {
        return (@cmd.none, state)
      }
      let state = state.remember_active(tab.workspace, key)
      if input.open {
        { ..state, shown: Some(key), last_open_seq: input.panel_op_seq, }.request_focus(
          key,
        )
      } else {
        (@cmd.none, state)
      }
    }
    TabClosed(key~) => {
      guard state.tab_by_key(key) is Some(tab) else {
        return (@cmd.none, state)
      }
      let was_shown = input.open && state.shown == Some(key)
      // If teardown needs a snapshot, `report_command` runs before `assoc_by`
      // unmounts the widget so `ui/xterm` can drain it before disposal.
      let cmds = tab.teardown_cmds(dispatch)
      let (close_cmd, dropped) = drop_tab(callbacks, state, input, key)
      let state = dropped.prune_early_exits()
      cmds.push(close_cmd)
      let state = focus_fallback_if_shown(state, input, was_shown, cmds)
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
      if tab.awaits_session(
          checkout_ready~,
          active_group=workspace_key(active_target),
        ) {
        begin_open_session(dispatch, state, tab, size)
      } else {
        let resized = tab.size != Some(size)
        let state = state.replace_tab({ ..tab, size: Some(size), })
        if resized && tab.phase is Running(session) {
          (session.send_resize(cols~, rows~), state)
        } else {
          (@cmd.none, state)
        }
      }
    }
    Opened(key~, session~) => {
      let early_exit = state.exited_before_open
        .iter()
        .find_first(exited => {
          session.matches(
            connection=exited.connection,
            id=exited.id,
            transport?=exited.transport,
          )
        })
      if early_exit is Some(exited) {
        // `terminal_exit` can beat this reply. Only the reply identifies
        // which opening tab owned the session, so retire it now and never
        // publish a `Running` state for a dead PTY.
        let state = {
          ..state,
          exited_before_open: state.exited_before_open.filter(entry => {
            entry != exited
          }),
        }
        guard state.tab_by_key(key) is Some(tab) &&
          tab.workspace.channel() == session.connection() &&
          tab.phase is Opening(..) else {
          return (discard_opening(key, session), state.prune_early_exits())
        }
        let pre_cmd = match tab.command {
          // A quick command (`true`, `ls`) is exactly this race. Its output
          // was buffered under the session nobody owned yet: render it, then
          // report it like any other exit.
          Some(_) => claim_opening(key, session)
          None => discard_opening(key, session)
        }
        finish_tab_exit(
          dispatch,
          callbacks,
          state,
          input,
          tab,
          code=exited.code,
          pre_cmds=[pre_cmd],
        )
      } else if state.tab_by_key(key) is Some(tab) &&
        tab.workspace.channel() == session.connection() &&
        tab.phase is Opening(sent_size~) {
        let cmds : Array[@cmd.Cmd] = [claim_opening(key, session)]
        if tab.size is Some(latest) && sent_size != latest {
          cmds.push(session.send_resize(cols=latest.cols, rows=latest.rows))
        }
        (
          @cmd.batch(cmds),
          state
          .replace_tab({ ..tab, phase: Running(session), })
          .prune_early_exits(),
        )
      } else {
        // The tab was closed while the open was in flight; the session
        // belongs to nobody, so retire it on its exact original transport.
        (
          @cmd.batch([session.send_close(), discard_opening(key, session)]),
          state.prune_early_exits(),
        )
      }
    }
    OpenFailed(key~, message~, uncertain~) =>
      match state.tab_by_key(key) {
        // Accept open/load failures only while the tab is still opening.
        Some({ command: Some(command), phase: Waiting | Opening(..), .. }) => {
          let (close_cmd, state) = retire_command_tab(
            callbacks, state, input, key,
          )
          let report_cmd = if uncertain {
            // The open request may have reached the host (e.g. malformed reply):
            // never restore the draft as guaranteed-unstarted.
            (callbacks.on_command_finished)(command.shell, None, "", true)
          } else {
            (callbacks.on_command_not_started)(command.shell, message)
          }
          (@cmd.batch([close_cmd, report_cmd]), state)
        }
        Some({ phase: Waiting | Opening(..), .. } as tab) =>
          (
            @cmd.none,
            state
            .replace_tab({ ..tab, phase: Failed(message~), input_pause: None, })
            .prune_early_exits(),
          )
        Some(_) | None => (@cmd.none, state)
      }
    InputPaused(key~, session_id~, failure~) => {
      guard state.tab_by_key(key) is Some(tab) else {
        return (@cmd.none, state)
      }
      let matches_phase = match (session_id, tab.phase) {
        (Some(id), Running(session)) => session.id() == id
        (None, Waiting | Opening(..)) => true
        _ => false
      }
      guard matches_phase else { return (@cmd.none, state) }
      let (cmd, tab) = apply_input_failure(dispatch, tab, failure)
      (cmd, state.replace_tab(tab))
    }
    InputAccepted(connection~) =>
      (
        @cmd.none,
        {
          ..state,
          interrupted_channels: state.interrupted_channels.filter(channel => {
            channel != connection
          }),
        },
      )
    ViewportResized(key~, cols~, rows~) => {
      guard state.tab_by_key(key) is Some(tab) else {
        return (@cmd.none, state)
      }
      let state = state.replace_tab({ ..tab, size: Some({ cols, rows, }), })
      if checkout_ready && tab.phase is Running(session) {
        (session.send_resize(cols~, rows~), state)
      } else {
        (@cmd.none, state)
      }
    }
    // The command's result is with the conversation now, so its tab has
    // served: it retires like a shell tab whose shell exited. A tab already
    // torn down (closed, disconnected) is simply not found.
    CommandFinished(shell~, exit_code~, output~, truncated~) => {
      let report_cmd = (callbacks.on_command_finished)(
        shell, exit_code, output, truncated,
      )
      match
        state.tabs
        .iter()
        .find_first(tab => {
          tab.command is Some(command) && command.shell == shell
        }) {
        Some(tab) => {
          let (close_cmd, next) = retire_command_tab(
            callbacks,
            state,
            input,
            tab.key,
          )
          (@cmd.batch([close_cmd, report_cmd]), next)
        }
        None => (report_cmd, state)
      }
    }
    CommandNotStarted(shell~, message~) =>
      ((callbacks.on_command_not_started)(shell, message), state)
    InputFailed(message~) => ((callbacks.on_input_failed)(message), state)
    LinkClicked(key~, url~) =>
      if input.open &&
        !state.is_closing_panel(input) &&
        state.active_tab(input.target).map(tab => tab.key) == Some(key) {
        ((callbacks.on_link)(url), state)
      } else {
        (@cmd.none, state)
      }
    SessionExited(channel~, transport~, id~, code~) =>
      match state.tab_by_session(channel, id, transport?) {
        Some(tab) =>
          finish_tab_exit(dispatch, callbacks, state, input, tab, code~)
        None =>
          if state.tabs.any(tab => {
              tab.workspace.channel() == channel && tab.phase is Opening(..)
            }) {
            // A command tab may be the one opening: keep the output buffered
            // for it until the reply says whose session this was.
            let commands_opening = state.tabs.any(tab => {
              tab.workspace.channel() == channel &&
              tab.phase is Opening(..) &&
              tab.command is Some(_)
            })
            let entry : EarlyExit = {
              connection: channel,
              transport,
              id,
              code,
            }
            (
              if commands_opening {
                @cmd.none
              } else {
                drop_pending(channel, transport, id)
              },
              if state.exited_before_open.any(exited => {
                  exited.connection == channel &&
                  exited.transport == transport &&
                  exited.id == id
                }) {
                state
              } else {
                {
                  ..state,
                  exited_before_open: state.exited_before_open + [entry],
                }
              },
            )
          } else {
            (drop_pending(channel, transport, id), state)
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
  let commands : Array[@cmd.Cmd] = [disconnect_pty(channel)]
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
      exited_before_open: state.exited_before_open.filter(exited => {
        exited.connection != channel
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
/// Idempotently coordinate component-local terminal state with the latest
/// `SyncProps`. Runs on mount and on `Command::sync()`: switching
/// conversations, opening the panel on an empty workspace, replaying ready
/// emulators, and focus handoff all converge here.
fn sync(
  dispatch : @cmd.Emit[Msg],
  state : State,
  input : SyncProps,
) -> (State, @cmd.Cmd) {
  let target = input.target
  let active_group = workspace_key(target)
  let closing_panel = match state.closing_panel {
    Some(closing) if input.open &&
      closing.op_seq == input.panel_op_seq &&
      active_group == Some(closing.group) => Some(closing)
    _ => None
  }
  let state = { ..state, closing_panel, }.prune_early_exits()
  if target.placement is None {
    // Preserve existing groups, but reveal none of them while this
    // conversation's group is unknown. A later placement reply can then
    // select or create the correct group without migrating any tab.
    return ({ ..state, shown: None, focus: None, }, @cmd.none)
  }
  if target.placement is Some(@interop.MissingWorktree(..)) {
    let (commands, state) = state.retire_session(
      dispatch,
      target.channel,
      target.session,
    )
    return ({ ..state, shown: None, focus: None, }, @cmd.batch(commands))
  }
  let commands : Array[@cmd.Cmd] = []
  let mut state = state
  let checkout_ready = target.placement is Some(placement) &&
    placement.is_ready()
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
  let closing_active = state.is_closing_panel(input)
  if input.open &&
    !closing_active &&
    target.connected &&
    state.visible_tabs(target).is_empty() &&
    !(target.channel is Cloud(..) &&
    state.interrupted_channels.contains(target.channel)) {
    let (cmd, next_state) = open_new_tab(
      state,
      target,
      panel_open=true,
      panel_op_seq=input.panel_op_seq,
    )
    commands.push(cmd)
    return (next_state, @cmd.batch(commands))
  }
  let desired = if input.open && !closing_active {
    state.active_tab(target).map(tab => tab.key)
  } else {
    None
  }
  let reopened = input.open &&
    !closing_active &&
    state.last_open_seq != input.panel_op_seq
  if desired != state.shown || reopened {
    state = {
      ..state,
      shown: desired,
      last_open_seq: if input.open {
        input.panel_op_seq
      } else {
        state.last_open_seq
      },
      focus: if input.open {
        state.focus
      } else {
        None
      },
    }
    if desired is Some(key) {
      let (focus_cmd, focused) = state.request_focus(key)
      commands.push(focus_cmd)
      state = focused
    }
  }
  (state, @cmd.batch(commands))
}
