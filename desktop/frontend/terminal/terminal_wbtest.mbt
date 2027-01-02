///|
/// A connected local conversation at `placement`: the context most cases below
/// start from.
fn test_session(connection : Connection, id : String) -> @pty.Session {
  @pty.Session::for_test(connection~, id~)
}

///|
fn local_ctx(
  session : String,
  placement : @interop.CheckoutPlacement,
) -> Target {
  {
    host_name: None,
    connection_notice: None,
    channel: Host(@interop.ChannelId::Local),
    session,
    placement: Some(placement),
    connected: true,
  }
}

///|
fn open_sync(target : Target, op_seq~ : Int32 = 1) -> SyncProps {
  { open: true, panel_op_seq: op_seq, target, }
}

///|
fn closed_sync(target : Target, op_seq~ : Int32 = 0) -> SyncProps {
  { open: false, panel_op_seq: op_seq, target, }
}

///|
priv struct RecordedCallbacks {
  panel_actions : Array[PanelAction]
  not_started : Array[(String, String)]
  finished : Array[(String, Int32?, String, Bool)]
  links : Array[String]
  input_failed : Array[String]
}

///|
fn recorded_callbacks() -> (Callbacks, RecordedCallbacks) {
  let rec : RecordedCallbacks = {
    panel_actions: [],
    not_started: [],
    finished: [],
    links: [],
    input_failed: [],
  }
  let callbacks : Callbacks = {
    on_panel_action: action => {
      rec.panel_actions.push(action)
      @cmd.none
    },
    on_command_not_started: (shell, msg) => {
      rec.not_started.push((shell, msg))
      @cmd.none
    },
    on_command_finished: (shell, exit_code, output, truncated) => {
      rec.finished.push((shell, exit_code, output, truncated))
      @cmd.none
    },
    on_link: url => {
      rec.links.push(url)
      @cmd.none
    },
    on_input_failed: msg => {
      rec.input_failed.push(msg)
      @cmd.none
    },
  }
  (callbacks, rec)
}

///|
fn noop_callbacks() -> Callbacks {
  recorded_callbacks().0
}

///|
test "Windows workspace paths use their final component as the tab label" {
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  guard @resource.of_path(@interop.ChannelId::Local, "/C:/Users/alice/project")
    is Some(workspace) else {
    fail("Windows resource fixture was invalid")
  }
  let ctx = local_ctx(
    "windows-workspace",
    @interop.WorkspaceRoot(root=workspace),
  )
  let (state, _) = sync(emit, State::empty(), open_sync(ctx))
  guard state.tabs.get(0) is Some(tab) else {
    fail("terminal tab was not opened")
  }
  assert_eq(tab.workspace_label, "project")
}

///|
test "an exit before the open reply cannot revive a dead terminal and requests panel close" {
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let (callbacks, rec) = recorded_callbacks()
  guard @resource.of_path(@interop.ChannelId::Local, "/work/project")
    is Some(workspace) else {
    fail("workspace resource fixture was invalid")
  }
  let ctx = local_ctx("exit-race", @interop.WorkspaceRoot(root=workspace))
  let input = open_sync(ctx, op_seq=4)
  let (opening, _) = sync(emit, State::empty(), input)
  let key = opening.tabs[0].key
  let (_, opening) = update(
    emit,
    callbacks,
    EmulatorReady(key~, cols=80, rows=24),
    opening,
    input,
  )
  let terminal_id = "terminal-exit-race"
  let (_, exited) = update(
    emit,
    callbacks,
    SessionExited(
      channel=Host(@interop.ChannelId::Local),
      transport=None,
      id=terminal_id,
      code=0,
    ),
    opening,
    input,
  )
  let expected_early : EarlyExit = {
    connection: Host(@interop.ChannelId::Local),
    transport: None,
    id: terminal_id,
    code: 0,
  }
  assert_true(exited.exited_before_open.contains(expected_early))
  let (_, replied) = update(
    emit,
    callbacks,
    Opened(
      key~,
      session=test_session(Host(@interop.ChannelId::Local), terminal_id),
    ),
    exited,
    input,
  )
  assert_true(replied.tabs.is_empty())
  assert_true(!replied.exited_before_open.contains(expected_early))
  assert_eq(rec.panel_actions, [CloseLastTab(op_seq=4)])
  // An intervening Sync before root processes CloseLastTab must NOT respawn a
  // replacement shell for the closing group.
  let (intervening, _) = sync(emit, replied, input)
  assert_true(intervening.tabs.is_empty())
  // Once root closes the panel (or advances op_seq), reopening creates a fresh shell.
  let (closed, _) = sync(emit, intervening, closed_sync(ctx, op_seq=5))
  assert_true(closed.closing_panel is None)
  let (reopened, _) = sync(emit, closed, open_sync(ctx, op_seq=6))
  assert_eq(reopened.tabs.length(), 1)
}

///|
test "targeted focus requests follow explicit reveals and never steal composer focus" {
  let (ctx, callbacks, _, emit) = command_fixture("focus-rules")
  let input = open_sync(ctx)
  // Opening an interactive shell targets it for focus.
  let (shell_open, _) = sync(emit, State::empty(), input)
  let shell_key = shell_open.tabs[0].key
  guard shell_open.focus is Some({ key: focus_key, seq: seq_a, }) else {
    fail("expected initial shell focus request")
  }
  assert_eq(focus_key, shell_key)
  // Running a foreground `!` command invalidates any unconsumed shell focus
  // request so automatic command retirement can never steal composer focus.
  let cmd_state = start_command(shell_open, emit, callbacks, input, "s-1", "ls")
  let cmd_key = cmd_state.tabs[1].key
  assert_true(cmd_state.focus is None)
  assert_eq(cmd_state.shown, Some(cmd_key))
  // Revealing a specific command by id selects and focuses its exact tab key.
  let cmd_state_2 = start_command(
    cmd_state, emit, callbacks, input, "s-2", "pwd",
  )
  let cmd_key_2 = cmd_state_2.tabs[2].key
  let (_, revealed_1) = update(
    emit,
    callbacks,
    External(Command::reveal_command(shell="s-1")),
    cmd_state_2,
    input,
  )
  assert_eq(revealed_1.shown, Some(cmd_key))
  assert_true(revealed_1.focus is Some({ key, .. }) && key == cmd_key)
  let (_, revealed_2) = update(
    emit,
    callbacks,
    External(Command::reveal_command(shell="s-2")),
    revealed_1,
    input,
  )
  assert_eq(revealed_2.shown, Some(cmd_key_2))
  assert_true(revealed_2.focus is Some({ key, .. }) && key == cmd_key_2)
  // Retiring the command automatically returns display to the shell without
  // issuing a focus request.
  let (_, retired) = update(
    emit,
    callbacks,
    CommandFinished(shell="s-1", exit_code=Some(0), output="", truncated=false),
    cmd_state,
    input,
  )
  assert_eq(retired.shown, Some(shell_key))
  assert_true(retired.focus is None)
  let (synced, _) = sync(emit, retired, input)
  assert_true(synced.focus is None)
  // Opening a second shell focuses it with a fresh seq; closing the inactive
  // first shell leaves focus untouched.
  let (_, two) = update(emit, callbacks, NewTerminal, synced, input)
  let second_key = two.tabs[1].key
  guard two.focus is Some({ key: second_focus_key, seq: seq_b, }) else {
    fail("expected focus on second shell")
  }
  assert_eq(second_focus_key, second_key)
  assert_true(seq_b > seq_a)
  let (_, closed_inactive) = update(
    emit,
    callbacks,
    TabClosed(key=shell_key),
    two,
    input,
  )
  assert_true(closed_inactive.focus == two.focus)
  // Opening a third shell and closing it (active) hands focus back to second.
  let (_, with_third) = update(
    emit,
    callbacks,
    NewTerminal,
    closed_inactive,
    input,
  )
  let third_key = with_third.tabs[1].key
  let (_, closed_active) = update(
    emit,
    callbacks,
    TabClosed(key=third_key),
    with_third,
    input,
  )
  assert_true(
    closed_active.focus is Some({ key, seq, }) &&
    key == second_key &&
    seq > with_third.next_focus_seq,
  )
  // RevealCommand for an already-retired command sets shown without focusing
  // an unrelated fallback shell.
  let (hidden, _) = sync(emit, closed_active, closed_sync(ctx, op_seq=2))
  let reveal_input = open_sync(ctx, op_seq=3)
  let (_, revealed_missing) = update(
    emit,
    callbacks,
    External(Command::reveal_command(shell="already-gone")),
    hidden,
    reveal_input,
  )
  assert_true(revealed_missing.focus is None)
  let (synced_missing, _) = sync(emit, revealed_missing, reveal_input)
  assert_true(synced_missing.focus is None)
  // Same-frame close+reopen (panel_op_seq advances while open) re-focuses.
  let (refocused, _) = sync(emit, synced_missing, open_sync(ctx, op_seq=4))
  assert_true(refocused.focus is Some({ key, .. }) && key == second_key)
}

///|
test "terminal UUIDs route independently of the focused device" {
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let callbacks = noop_callbacks()
  guard @resource.of_path(@interop.ChannelId::Local, "/work/project")
    is Some(local_workspace) else {
    fail("local workspace resource fixture was invalid")
  }
  let local_ctx = local_ctx(
    "shared-session",
    @interop.WorkspaceRoot(root=local_workspace),
  )
  let remote : @interop.ChannelId = Remote("device-1")
  guard @resource.of_path(remote, "/work/project") is Some(remote_workspace) else {
    fail("remote workspace resource fixture was invalid")
  }
  let remote_ctx : Target = {
    ..local_ctx,
    channel: Host(remote),
    placement: Some(@interop.WorkspaceRoot(root=remote_workspace)),
  }
  let (local_opening, _) = sync(emit, State::empty(), open_sync(local_ctx))
  let local_key = local_opening.tabs[0].key
  let (_, local_opening) = update(
    emit,
    callbacks,
    EmulatorReady(key=local_key, cols=80, rows=24),
    local_opening,
    open_sync(local_ctx),
  )
  let local_id = "terminal-local"
  let (_, local_running) = update(
    emit,
    callbacks,
    Opened(
      key=local_key,
      session=test_session(Host(@interop.ChannelId::Local), local_id),
    ),
    local_opening,
    open_sync(local_ctx),
  )
  let (_, both_opening) = update(
    emit,
    callbacks,
    NewTerminal,
    local_running,
    open_sync(remote_ctx),
  )
  let remote_key = both_opening.tabs[1].key
  let (_, both_opening) = update(
    emit,
    callbacks,
    EmulatorReady(key=remote_key, cols=80, rows=24),
    both_opening,
    open_sync(remote_ctx),
  )
  let remote_id = "terminal-remote"
  let (_, both_running) = update(
    emit,
    callbacks,
    Opened(key=remote_key, session=test_session(Host(remote), remote_id)),
    both_opening,
    open_sync(remote_ctx),
  )
  inspect(both_running.tabs.length(), content="2")
  let (_, remote_exited) = update(
    emit,
    callbacks,
    External(
      Command::session_exited(channel=Host(remote), id=remote_id, code=0),
    ),
    both_running,
    open_sync(remote_ctx),
  )
  inspect(remote_exited.tabs.length(), content="1")
  guard remote_exited.tabs.get(0) is Some(tab) else {
    fail("local terminal was not preserved")
  }
  assert_true(
    tab.workspace is Project(@interop.ChannelId::Local, resource) &&
    resource.path == "/work/project",
  )
  assert_true(tab.phase is Running(s) && s.id() == local_id)
}

///|
test "a disconnected channel retires only its terminal tabs" {
  let local_channel : @interop.ChannelId = @interop.ChannelId::Local
  let remote : @interop.ChannelId = Remote("device-1")
  guard @resource.of_path(local_channel, "/local") is Some(local_workspace) &&
    @resource.of_path(remote, "/remote") is Some(remote_workspace) else {
    fail("terminal workspace resource fixtures were invalid")
  }
  let state : State = {
    tabs: [
      {
        key: "tab-local",
        workspace: Project(local_channel, local_workspace),
        workspace_label: "local",
        session: "local",
        workspace_path: Some(local_workspace),
        phase: Running(test_session(Host(local_channel), "terminal-local")),
        size: Some({ cols: 80, rows: 24, }),
        command: None,
        input_pause: None,
      },
      {
        key: "tab-remote",
        workspace: Project(remote, remote_workspace),
        workspace_label: "remote",
        session: "remote",
        workspace_path: Some(remote_workspace),
        phase: Running(test_session(Host(remote), "terminal-remote")),
        size: Some({ cols: 80, rows: 24, }),
        command: None,
        input_pause: None,
      },
    ],
    active: [
      (Project(local_channel, local_workspace), "tab-local"),
      (Project(remote, remote_workspace), "tab-remote"),
    ],
    shown: Some("tab-remote"),
    focus: Some({ key: "tab-remote", seq: 1, }),
    next_focus_seq: 1,
    last_open_seq: 1,
    closing_panel: None,
    exited_before_open: [
      {
        connection: Host(remote),
        transport: None,
        id: "exited-remote",
        code: 0,
      },
      {
        connection: Host(local_channel),
        transport: None,
        id: "exited-local",
        code: 0,
      },
    ],
    interrupted_channels: [],
    cloud_failures: [],
  }
  let (_, disconnected) = disconnect(
    @cmd.Emit(_ => @cmd.none),
    state,
    Host(remote),
  )
  inspect(disconnected.tabs.length(), content="1")
  assert_true(
    disconnected.tabs[0].workspace
    is Project(@interop.ChannelId::Local, resource) &&
    resource.path == "/local",
  )
  assert_true(disconnected.shown is None)
  assert_true(
    disconnected.exited_before_open ==
    [
      {
        connection: Host(local_channel),
        transport: None,
        id: "exited-local",
        code: 0,
      },
    ],
  )
}

///|
test "an open panel waits for a reconnected channel before replacing its PTY" {
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let remote : @interop.ChannelId = @interop.ChannelId::Remote("device-1")
  guard @resource.of_path(remote, "/scratch/reconnect") is Some(scratch_root) else {
    fail("scratch resource fixture was invalid")
  }
  let disconnected_ctx : Target = {
    host_name: None,
    connection_notice: None,
    channel: Host(remote),
    session: "reconnect",
    placement: Some(@interop.Scratch(store=None, root=Some(scratch_root))),
    connected: false,
  }
  let (still_waiting, _) = sync(
    emit,
    State::empty(),
    open_sync(disconnected_ctx),
  )
  assert_true(still_waiting.tabs.is_empty())
  let (reconnected, _) = sync(
    emit,
    still_waiting,
    open_sync({ ..disconnected_ctx, connected: true, }),
  )
  inspect(reconnected.tabs.length(), content="1")
  assert_true(
    reconnected.tabs[0].workspace
    is Scratch(@interop.ChannelId::Remote("device-1"), "reconnect"),
  )
}

///|
test "a missing checkout refuses new PTYs and retires only its conversation" {
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let callbacks = noop_callbacks()
  guard @resource.of_path(@interop.ChannelId::Local, "/work/project")
    is Some(workspace) &&
    @resource.of_path(@interop.ChannelId::Local, "/work/worktrees/wt")
    is Some(worktree_root) else {
    fail("workspace resource fixture was invalid")
  }
  let ctx = local_ctx(
    "missing",
    @interop.Worktree(project=workspace, name="wt", root=worktree_root),
  )
  let (opening, _) = sync(emit, State::empty(), open_sync(ctx))
  let opening_key = opening.tabs[0].key
  let (_, opening) = update(
    emit,
    callbacks,
    EmulatorReady(key=opening_key, cols=80, rows=24),
    opening,
    open_sync(ctx),
  )
  let (_, running) = update(
    emit,
    callbacks,
    Opened(
      key=opening_key,
      session=test_session(Host(@interop.ChannelId::Local), "terminal-missing"),
    ),
    opening,
    open_sync(ctx),
  )
  let other_ctx = {
    ..ctx,
    session: "other",
    placement: Some(@interop.WorkspaceRoot(root=workspace)),
  }
  let (_, other_opening) = update(
    emit,
    callbacks,
    NewTerminal,
    running,
    open_sync(other_ctx),
  )
  let other_key = other_opening.tabs[1].key
  let (_, other_opening) = update(
    emit,
    callbacks,
    EmulatorReady(key=other_key, cols=80, rows=24),
    other_opening,
    open_sync(other_ctx),
  )
  let (_, both_running) = update(
    emit,
    callbacks,
    Opened(
      key=other_key,
      session=test_session(Host(@interop.ChannelId::Local), "terminal-other"),
    ),
    other_opening,
    open_sync(other_ctx),
  )
  // Explicit RetireSession retires only "missing" even while viewing "other".
  let (_, retired_bg) = update(
    emit,
    callbacks,
    External(Command::retire_session(channel=Host(Local), session="missing")),
    both_running,
    open_sync(other_ctx),
  )
  assert_eq(retired_bg.tabs.length(), 1)
  assert_eq(retired_bg.tabs[0].session, "other")
  // MissingWorktree in sync also retires cleanly and refuses new tabs.
  let missing_ctx = {
    ..ctx,
    placement: Some(@interop.MissingWorktree(project=workspace, name="wt")),
  }
  let (retired, _) = sync(emit, both_running, open_sync(missing_ctx))
  assert_eq(retired.tabs.length(), 1)
  assert_eq(retired.tabs[0].session, "other")
  assert_true(retired.shown is None)
  let (still_retired, _) = sync(emit, retired, open_sync(missing_ctx))
  assert_true(still_retired == retired)
  let empty = State::empty()
  let (_, new_refused) = update(
    emit,
    callbacks,
    NewTerminal,
    empty,
    open_sync(missing_ctx),
  )
  assert_true(new_refused == empty)
}

///|
test "a worktree conversation never reuses the main checkout terminal group" {
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  guard @resource.of_path(@interop.ChannelId::Local, "/work/project")
    is Some(workspace) &&
    @resource.of_path(@interop.ChannelId::Local, "/work/worktrees/wt-1")
    is Some(worktree_root) else {
    fail("workspace resource fixture was invalid")
  }
  let main = local_ctx("main-chat", @interop.WorkspaceRoot(root=workspace))
  let (main_opening, _) = sync(emit, State::empty(), open_sync(main))
  let worktree = {
    ..main,
    session: "worktree-chat",
    placement: Some(
      @interop.Worktree(project=workspace, name="wt-1", root=worktree_root),
    ),
  }
  // The panel is already open, but the worktree group is empty, so sync must
  // create a second tab rather than reveal the main checkout's tab.
  let (separated, _) = sync(emit, main_opening, open_sync(worktree))
  assert_eq(separated.tabs.length(), 2)
  assert_true(
    separated.tabs[0].workspace == Project(@interop.ChannelId::Local, workspace),
  )
  assert_true(
    separated.tabs[1].workspace ==
    Worktree(@interop.ChannelId::Local, workspace, "wt-1"),
  )
}

///|
test "an unresolved placement cannot reveal or create a project terminal" {
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let callbacks = noop_callbacks()
  guard @resource.of_path(@interop.ChannelId::Local, "/work/project")
    is Some(workspace) &&
    @resource.of_path(@interop.ChannelId::Local, "/work/worktrees/wt-1")
    is Some(worktree_root) else {
    fail("workspace resource fixture was invalid")
  }
  let main = local_ctx("main-chat", @interop.WorkspaceRoot(root=workspace))
  let (project_opening, _) = sync(emit, State::empty(), open_sync(main))
  let unresolved : Target = {
    ..main,
    session: "restored-chat",
    placement: None,
  }
  // The existing project tab stays alive for its owner, but the restored
  // conversation cannot see it or create another tab under the same key.
  let (waiting, _) = sync(emit, project_opening, open_sync(unresolved))
  assert_eq(waiting.tabs.length(), 1)
  assert_true(waiting.shown is None)
  let (_, new_refused) = update(
    emit,
    callbacks,
    NewTerminal,
    waiting,
    open_sync(unresolved),
  )
  assert_true(new_refused == waiting)
  // Once the list identifies the worktree, the already-open panel creates a
  // correctly isolated worktree tab instead of migrating the project tab.
  let resolved = {
    ..unresolved,
    placement: Some(
      @interop.Worktree(project=workspace, name="wt-1", root=worktree_root),
    ),
  }
  let (separated, _) = sync(emit, waiting, open_sync(resolved))
  assert_eq(separated.tabs.length(), 2)
  assert_true(
    separated.tabs[1].workspace ==
    Worktree(@interop.ChannelId::Local, workspace, "wt-1"),
  )
}

///|
/// A workspace ready to host a terminal, and an emitter + callbacks that
/// record what the component dispatches.
fn command_fixture(
  session : String,
) -> (Target, Callbacks, RecordedCallbacks, @cmd.Emit[Msg]) {
  guard @resource.of_path(@interop.ChannelId::Local, "/work/project")
    is Some(workspace) else {
    abort("workspace resource fixture was invalid")
  }
  let ctx = local_ctx(session, @interop.WorkspaceRoot(root=workspace))
  let (callbacks, rec) = recorded_callbacks()
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  (ctx, callbacks, rec, emit)
}

///|
fn start_command(
  state : State,
  emit : @cmd.Emit[Msg],
  callbacks : Callbacks,
  input : SyncProps,
  shell : String,
  command : String,
  target? : Target,
) -> State {
  let target = target.unwrap_or(input.target)
  let (_, started) = update(
    emit,
    callbacks,
    External(Command::run_command(target~, shell~, command~)),
    state,
    input,
  )
  started
}

///|
test "checkout loss retires a reusable Cloud shell without stopping a running command" {
  let (_, callbacks, _, emit) = command_fixture("cloud")
  let target = Target::cloud(
    account="user",
    session="session",
    ready=true,
    epoch=1,
  )
  let input = open_sync(target)
  let (shell, _) = sync(emit, State::empty(), input)
  let state = start_command(shell, emit, callbacks, input, "one", "make")
  let running = {
    ..state,
    tabs: state.tabs.map(tab => {
      ..tab,
      phase: Running(test_session(target.channel, tab.key)),
    }),
  }
  assert_eq(running.tabs.length(), 2)
  let (_, retired) = running.retire_session(
    emit,
    target.channel,
    target.session,
  )
  assert_true(retired.tabs is [{ command: Some({ shell: "one", .. }), .. }])
}

///|
test "a ! command gets its own tab without opening the panel" {
  let (ctx, callbacks, rec, emit) = command_fixture("run-command")
  let state = start_command(
    State::empty(),
    emit,
    callbacks,
    closed_sync(ctx),
    "s-1",
    "moon test",
  )
  assert_true(rec.panel_actions.is_empty())
  guard state.tabs is [tab] else { fail("expected exactly one tab") }
  assert_true(tab.phase is Waiting)
  assert_true(tab.command is Some({ shell: "s-1", text: "moon test", }))
  // It is the tab the panel shows once the user opens it.
  let (_, revealed) = update(
    emit,
    callbacks,
    External(Command::reveal_command(shell="s-1")),
    state,
    open_sync(ctx),
  )
  assert_true(revealed.active_tab(ctx) is Some({ key, .. }) && key == tab.key)
  assert_eq(revealed.shown, Some(tab.key))
}

///|
test "a ! command cannot run where no terminal can and reports CommandNotStarted via External" {
  let (ctx, callbacks, rec, emit) = command_fixture("no-terminal")
  let away = { ..ctx, connected: false, }
  assert_eq(away.readiness(), Unavailable)
  let unplaced = { ..ctx, placement: None, }
  assert_eq(unplaced.readiness(), Unresolved)
  let (_, after_away) = update(
    emit,
    callbacks,
    External(Command::run_command(target=away, shell="s-1", command="ls")),
    State::empty(),
    closed_sync(ctx),
  )
  assert_true(after_away.tabs.is_empty())
  assert_true(rec.not_started is [("s-1", _)])
}

///|
test "a command tab waits for its report after exit, then retires" {
  let (ctx, callbacks, rec, emit) = command_fixture("exit-command")
  let input = closed_sync(ctx)
  let opening = start_command(
    State::empty(),
    emit,
    callbacks,
    input,
    "s-1",
    "ls",
  )
  let key = opening.tabs[0].key
  let (_, opening) = update(
    emit,
    callbacks,
    EmulatorReady(key~, cols=80, rows=24),
    opening,
    input,
  )
  let (_, running) = update(
    emit,
    callbacks,
    Opened(key~, session=test_session(Host(@interop.ChannelId::Local), "pty-1")),
    opening,
    input,
  )
  assert_true(running.tabs[0].phase is Running(_))
  let (_, exited) = update(
    emit,
    callbacks,
    SessionExited(
      channel=Host(@interop.ChannelId::Local),
      transport=None,
      id="pty-1",
      code=2,
    ),
    running,
    input,
  )
  // Still there: the report has to read its screen first.
  guard exited.tabs is [tab] else { fail("the exited tab was dropped") }
  assert_true(tab.phase is Exited(code=2))
  // Late input pause events are ignored once the session exited.
  let (_, after_pause) = update(
    emit,
    callbacks,
    InputPaused(key~, session_id=Some("pty-1"), failure=ConnectionLost),
    exited,
    input,
  )
  assert_true(after_pause == exited)
  let (_, reported) = update(
    emit,
    callbacks,
    CommandFinished(shell="s-1", exit_code=Some(2), output="", truncated=false),
    exited,
    input,
  )
  assert_true(reported.tabs.is_empty())
  assert_eq(rec.finished, [("s-1", Some(2), "", false)])
}

///|
test "a quick command that exits before its open reply still reports" {
  let (ctx, callbacks, _, emit) = command_fixture("quick-command")
  let input = closed_sync(ctx)
  let opening = start_command(
    State::empty(),
    emit,
    callbacks,
    input,
    "s-1",
    "true",
  )
  let key = opening.tabs[0].key
  let (_, opening) = update(
    emit,
    callbacks,
    EmulatorReady(key~, cols=80, rows=24),
    opening,
    input,
  )
  let (_, early) = update(
    emit,
    callbacks,
    SessionExited(
      channel=Host(@interop.ChannelId::Local),
      transport=None,
      id="pty-quick",
      code=0,
    ),
    opening,
    input,
  )
  assert_true(
    early.exited_before_open ==
    [
      {
        connection: Host(@interop.ChannelId::Local),
        transport: None,
        id: "pty-quick",
        code: 0,
      },
    ],
  )
  let (_, replied) = update(
    emit,
    callbacks,
    Opened(
      key~,
      session=test_session(Host(@interop.ChannelId::Local), "pty-quick"),
    ),
    early,
    input,
  )
  guard replied.tabs is [tab] else { fail("the command tab was dropped") }
  assert_true(tab.phase is Exited(code=0))
  assert_true(replied.exited_before_open.is_empty())
}

///|
test "a command whose session cannot open is handed back" {
  let (ctx, callbacks, rec, emit) = command_fixture("failed-command")
  let input = closed_sync(ctx)
  let opening = start_command(
    State::empty(),
    emit,
    callbacks,
    input,
    "s-1",
    "ls",
  )
  let key = opening.tabs[0].key
  let (_, failed) = update(
    emit,
    callbacks,
    OpenFailed(key~, message="no workspace", uncertain=false),
    opening,
    input,
  )
  assert_true(failed.tabs.is_empty())
  assert_eq(rec.not_started, [("s-1", "no workspace")])
}

///|
test "a command whose open reply is uncertain reports cancelled instead of restoring draft" {
  let (ctx, callbacks, rec, emit) = command_fixture("uncertain-command")
  let input = closed_sync(ctx)
  let opening = start_command(
    State::empty(),
    emit,
    callbacks,
    input,
    "s-u",
    "deploy",
  )
  let key = opening.tabs[0].key
  let (_, failed) = update(
    emit,
    callbacks,
    OpenFailed(key~, message="malformed reply", uncertain=true),
    opening,
    input,
  )
  assert_true(failed.tabs.is_empty())
  assert_true(rec.not_started.is_empty())
  assert_eq(rec.finished, [("s-u", None, "", true)])
}

///|
fn recording_emit(messages : Array[Msg]) -> @cmd.Emit[Msg] {
  @cmd.Emit(msg => {
    messages.push(msg)
    @cmd.none
  })
}

///|
test "only a command tab still running owes a report when torn down" {
  let (ctx, callbacks, _, _) = command_fixture("abandoned-command")
  let messages : Array[Msg] = []
  let emit = recording_emit(messages)
  let input = closed_sync(ctx)
  let waiting = start_command(
    State::empty(),
    emit,
    callbacks,
    input,
    "s-1",
    "sleep 9",
  )
  let tab = waiting.tabs[0]
  assert_true(tab.abandoned(emit) is Some(_))
  assert_true(
    { ..tab, phase: Running(test_session(ctx.channel, "pty-ab")), }.abandoned(
      emit,
    )
    is Some(_),
  )
  // Neither Waiting nor Running should report before taking its snapshot.
  assert_true(messages.is_empty())
  assert_true({ ..tab, phase: Exited(code=0), }.abandoned(emit) is None)
  assert_true({ ..tab, command: None, }.abandoned(emit) is None)
  let shell = {
    ..tab,
    command: None,
    phase: Opening(sent_size={ cols: 80, rows: 24, }),
  }
  assert_true(shell.abandoned(emit) is None)
  // Closing it retires the tab like any other.
  let (_, closed) = update(
    emit,
    callbacks,
    TabClosed(key=tab.key),
    waiting,
    input,
  )
  assert_true(closed.tabs.is_empty())
}

///|
test "a signal-killed session has no exit code of its own" {
  assert_eq(exit_code_of(0), Some(0))
  assert_eq(exit_code_of(130), Some(130))
  assert_eq(exit_code_of(-1), None)
}

///|
test "a command tab opens its session whatever conversation is on screen" {
  let (ctx, callbacks, _, emit) = command_fixture("background-command")
  let opening = start_command(
    State::empty(),
    emit,
    callbacks,
    closed_sync(ctx),
    "s-1",
    "moon test",
  )
  // The conversation on screen may have no resolved checkout; a shell tab
  // waits for it, the command tab does not.
  let tab = opening.tabs[0]
  assert_true(tab.awaits_session(checkout_ready=false, active_group=None))
  assert_false(
    { ..tab, command: None, }.awaits_session(
      checkout_ready=false,
      active_group=Some(tab.workspace),
    ),
  )
  assert_true(
    { ..tab, command: None, }.awaits_session(
      checkout_ready=true,
      active_group=Some(tab.workspace),
    ),
  )
  assert_false(
    {
      ..tab,
      phase: Running(test_session(Host(@interop.ChannelId::Local), "pty-bg")),
    }.awaits_session(checkout_ready=true, active_group=Some(tab.workspace)),
  )
}

///|
test "a command for a workspace that is not on screen leaves the display alone" {
  let (ctx, callbacks, _, emit) = command_fixture("off-screen-command")
  guard @resource.of_path(@interop.ChannelId::Local, "/work/other")
    is Some(other_ws) else {
    fail("invalid fixture")
  }
  let other_ctx = local_ctx("other-chat", @interop.WorkspaceRoot(root=other_ws))
  // The user's own shell is on screen in the open panel.
  let (shell, _) = sync(emit, State::empty(), open_sync(ctx))
  let shown = shell.shown
  let started = start_command(
    shell,
    emit,
    callbacks,
    open_sync(ctx),
    "s-1",
    "moon test",
    target=other_ctx,
  )
  assert_eq(started.tabs.length(), 2)
  assert_true(started.shown == shown)
  // The foreground group's remembered tab is still the shell.
  assert_true(started.active_tab(ctx) is Some({ command: None, .. }))
}

///|
test "readiness replays when returning from unresolved placement and never leaks across workspaces" {
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let callbacks = noop_callbacks()
  guard @resource.of_path(@interop.ChannelId::Local, "/work/a") is Some(ws_a) &&
    @resource.of_path(@interop.ChannelId::Local, "/work/c") is Some(ws_c) else {
    fail("invalid workspace fixtures")
  }
  let ctx_a = local_ctx("chat-a", @interop.WorkspaceRoot(root=ws_a))
  let ctx_b = { ..ctx_a, session: "chat-b", placement: None, }
  let ctx_c = local_ctx("chat-c", @interop.WorkspaceRoot(root=ws_c))
  // Ordering 1: Open A -> unresolved B -> EmulatorReady A -> ready C -> return A.
  let (opened_a, _) = sync(emit, State::empty(), open_sync(ctx_a))
  let key_a = opened_a.tabs[0].key
  let (parked, _) = sync(emit, opened_a, open_sync(ctx_b))
  let (_, recorded) = update(
    emit,
    callbacks,
    EmulatorReady(key=key_a, cols=100, rows=30),
    parked,
    open_sync(ctx_b),
  )
  assert_true(recorded.tabs[0].phase is Waiting)
  assert_eq(recorded.tabs[0].size, Some({ cols: 100, rows: 30, }))
  let (at_c, _) = sync(emit, recorded, open_sync(ctx_c))
  assert_true(at_c.tabs[0].phase is Waiting)
  let (back_at_a, _) = sync(emit, at_c, open_sync(ctx_a))
  assert_true(
    back_at_a.tabs[0].phase is Opening(sent_size={ cols: 100, rows: 30, }),
  )

  // Ordering 2: Open A -> unresolved B -> ready C -> EmulatorReady A -> return A.
  let (opened_a2, _) = sync(emit, State::empty(), open_sync(ctx_a))
  let key_a2 = opened_a2.tabs[0].key
  let (parked2, _) = sync(emit, opened_a2, open_sync(ctx_b))
  let (at_c2, _) = sync(emit, parked2, open_sync(ctx_c))
  let (_, ready_while_at_c) = update(
    emit,
    callbacks,
    EmulatorReady(key=key_a2, cols=90, rows=28),
    at_c2,
    open_sync(ctx_c),
  )
  assert_true(ready_while_at_c.tabs[0].phase is Waiting)
  assert_eq(ready_while_at_c.tabs[0].size, Some({ cols: 90, rows: 28, }))
  let (back_at_a2, _) = sync(emit, ready_while_at_c, open_sync(ctx_a))
  assert_true(
    back_at_a2.tabs[0].phase is Opening(sent_size={ cols: 90, rows: 28, }),
  )
}

///|
test "pre-open resizes update tab size independently of sent_size" {
  let (ctx, callbacks, _, emit) = command_fixture("pre-open-resize")
  let input = open_sync(ctx)
  let (state, _) = sync(emit, State::empty(), input)
  let key = state.tabs[0].key
  let (_, state) = update(
    emit,
    callbacks,
    EmulatorReady(key~, cols=80, rows=24),
    state,
    input,
  )
  assert_true(state.tabs[0].phase is Opening(sent_size={ cols: 80, rows: 24, }))
  let (_, resized) = update(
    emit,
    callbacks,
    ViewportResized(key~, cols=120, rows=40),
    state,
    input,
  )
  assert_eq(resized.tabs[0].size, Some({ cols: 120, rows: 40, }))
  assert_true(
    resized.tabs[0].phase is Opening(sent_size={ cols: 80, rows: 24, }),
  )
  let (_, running) = update(
    emit,
    callbacks,
    Opened(key~, session=test_session(ctx.channel, "pty-1")),
    resized,
    input,
  )
  assert_true(running.tabs[0].phase is Running(_))
  assert_eq(running.tabs[0].size, Some({ cols: 120, rows: 40, }))
}

///|
test "abandoning an opening command reports truncated output and ignores late OpenFailed" {
  let (ctx, callbacks, rec, emit) = command_fixture("late-open-fail")
  let input = closed_sync(ctx)
  let opening = start_command(
    State::empty(),
    emit,
    callbacks,
    input,
    "s-1",
    "sleep 5",
  )
  let key = opening.tabs[0].key
  let (_, opening) = update(
    emit,
    callbacks,
    EmulatorReady(key~, cols=80, rows=24),
    opening,
    input,
  )
  // Inject an unrelated early exit while this open is pending.
  let (_, with_early) = update(
    emit,
    callbacks,
    SessionExited(
      channel=ctx.channel,
      transport=None,
      id="unrelated-pty",
      code=0,
    ),
    opening,
    input,
  )
  assert_eq(with_early.exited_before_open.length(), 1)
  // Output may already be buffered even without an early exit. Neither
  // teardown can attribute a PTY (or its exit code) to this tab yet.
  let cases : Array[(State, Msg)] = [
    (with_early, TabClosed(key~)),
    (opening, External(Command::disconnect_host(channel=Local))),
  ]
  for (before, action) in cases {
    let messages : Array[Msg] = []
    let record = recording_emit(messages)
    let (_, closed) = update(record, callbacks, action, before, input)
    assert_true(closed.tabs.is_empty())
    assert_true(closed.exited_before_open.is_empty())
    assert_true(
      messages
      is [
        CommandFinished(shell="s-1", exit_code=None, output="", truncated=true),
      ],
    )
    // Late OpenFailed must not restore the draft or report a second result.
    let (_, after_fail) = update(
      record,
      callbacks,
      OpenFailed(key~, message="late failure", uncertain=false),
      closed,
      input,
    )
    assert_true(after_fail == closed)
    assert_true(rec.not_started.is_empty())
    assert_eq(messages.length(), 1)
  }
}

///|
test "OpenFailed is accepted in Waiting/Opening and ignored once Running" {
  let (ctx, callbacks, rec, emit) = command_fixture("open-fail-guard")
  let cmd_opening = start_command(
    State::empty(),
    emit,
    callbacks,
    closed_sync(ctx),
    "s-load",
    "ls",
  )
  let cmd_key = cmd_opening.tabs[0].key
  let (_, failed) = update(
    emit,
    callbacks,
    OpenFailed(
      key=cmd_key,
      message="xterm bundle is unavailable",
      uncertain=false,
    ),
    cmd_opening,
    closed_sync(ctx),
  )
  assert_true(failed.tabs.is_empty())
  assert_eq(rec.not_started, [("s-load", "xterm bundle is unavailable")])
  let (shell, _) = sync(emit, State::empty(), open_sync(ctx))
  let shell_key = shell.tabs[0].key
  let (_, shell) = update(
    emit,
    callbacks,
    EmulatorReady(key=shell_key, cols=80, rows=24),
    shell,
    open_sync(ctx),
  )
  let (_, running) = update(
    emit,
    callbacks,
    Opened(key=shell_key, session=test_session(ctx.channel, "pty-run")),
    shell,
    open_sync(ctx),
  )
  let (_, after_late_fail) = update(
    emit,
    callbacks,
    OpenFailed(key=shell_key, message="stale", uncertain=false),
    running,
    open_sync(ctx),
  )
  assert_true(after_late_fail == running)
}

///|
test "PanelViewState stays equal across ViewportResized and changes on InputPaused" {
  let (ctx, callbacks, _, emit) = command_fixture("panel-view-memo")
  let input = open_sync(ctx)
  let (opened, _) = sync(emit, State::empty(), input)
  let key = opened.tabs[0].key
  let opening_view = opened.panel_view_state(ctx, maximized=false)
  let (_, ready) = update(
    emit,
    callbacks,
    EmulatorReady(key~, cols=80, rows=24),
    opened,
    input,
  )
  assert_true(ready.panel_view_state(ctx, maximized=false) == opening_view)
  let (_, running) = update(
    emit,
    callbacks,
    Opened(key~, session=test_session(ctx.channel, "pty-memo")),
    ready,
    input,
  )
  let before = running.panel_view_state(ctx, maximized=false)
  let (_, resized) = update(
    emit,
    callbacks,
    ViewportResized(key~, cols=120, rows=40),
    running,
    input,
  )
  assert_true(resized != running)
  assert_true(resized.panel_view_state(ctx, maximized=false) == before)
  assert_true(resized.panel_view_state(ctx, maximized=true) != before)
  let (_, paused) = update(
    emit,
    callbacks,
    InputPaused(
      key~,
      session_id=Some("pty-memo"),
      failure=WriteFailed("broken pipe"),
    ),
    resized,
    input,
  )
  assert_true(paused.panel_view_state(ctx, maximized=false) != before)
}

///|
test "CloseActive closes the last tab with CloseLastTab and suppresses respawn until op_seq advances" {
  let (ctx, callbacks, rec, emit) = command_fixture("close-last-tab")
  let input = open_sync(ctx, op_seq=7)
  let (opened, _) = sync(emit, State::empty(), input)
  assert_eq(opened.tabs.length(), 1)
  let (_, closed) = update(
    emit,
    callbacks,
    External(Command::close_active()),
    opened,
    input,
  )
  assert_true(closed.tabs.is_empty())
  assert_eq(rec.panel_actions, [CloseLastTab(op_seq=7)])
  // Same op_seq Sync does not respawn a shell.
  let (still_empty, _) = sync(emit, closed, input)
  assert_true(still_empty.tabs.is_empty())
  // Switching to another workspace group while panel remains open spawns that
  // group's shell and clears the closing tombstone.
  guard @resource.of_path(@interop.ChannelId::Local, "/work/other")
    is Some(other_ws) else {
    fail("invalid fixture")
  }
  let other_ctx = local_ctx("other-chat", @interop.WorkspaceRoot(root=other_ws))
  let (other_open, _) = sync(emit, still_empty, open_sync(other_ctx, op_seq=8))
  assert_eq(other_open.tabs.length(), 1)
  assert_true(other_open.closing_panel is None)
}

///|
test "Controller fences stale bindings and reports unmounted RunCommand" {
  let (ctx, _, _, _) = command_fixture("ctrl-fence")
  let ctrl = Controller()
  let delivered_a : Array[Msg] = []
  let delivered_b : Array[Msg] = []
  let not_started : Array[(String, String)] = []
  let on_not_started = (shell : String, message : String) => {
    not_started.push((shell, message))
    @cmd.none
  }
  let run_cmd = Command::run_command(
    target=ctx,
    shell="s-unbound",
    command="echo hi",
  )
  // Unmounted controller fails RunCommand explicitly instead of dropping it.
  ctrl.deliver(None, run_cmd, on_command_not_started=on_not_started) |> ignore
  assert_eq(not_started.length(), 1)
  assert_eq(not_started[0].0, "s-unbound")
  // Non-RunCommand on unmounted controller is silently ignored.
  ctrl.deliver(
    None,
    Command::close_active(),
    on_command_not_started=on_not_started,
  )
  |> ignore
  assert_eq(not_started.length(), 1)
  // Bind instance A and deliver a matching command.
  let id_a = ctrl.bind(
    @cmd.Emit(msg => {
      delivered_a.push(msg)
      @cmd.none
    }),
  )
  ctrl.deliver(
    Some(id_a),
    Command::close_active(),
    on_command_not_started=on_not_started,
  )
  |> ignore
  assert_eq(delivered_a.length(), 1)
  // Rebind to instance B; a command captured against instance A must NOT reach B
  // and must report CommandNotStarted when it is a RunCommand.
  ctrl.unbind(id_a)
  let id_b = ctrl.bind(
    @cmd.Emit(msg => {
      delivered_b.push(msg)
      @cmd.none
    }),
  )
  ctrl.deliver(
    Some(id_a),
    Command::run_command(target=ctx, shell="s-stale", command="pwd"),
    on_command_not_started=on_not_started,
  )
  |> ignore
  assert_true(delivered_b.is_empty())
  assert_eq(not_started.length(), 2)
  assert_eq(not_started[1].0, "s-stale")
  // Unbinding with a stale id must not clear instance B's binding.
  ctrl.unbind(id_a)
  ctrl.deliver(
    Some(id_b),
    Command::close_active(),
    on_command_not_started=on_not_started,
  )
  |> ignore
  assert_eq(delivered_b.length(), 1)
}

///|
test "same_workspace matches shared Host projects and distinguishes other groups" {
  guard @resource.of_path(@interop.ChannelId::Local, "/work/project-a")
    is Some(proj_a) &&
    @resource.of_path(@interop.ChannelId::Local, "/work/project-b")
    is Some(proj_b) &&
    @resource.of_path(@interop.ChannelId::Local, "/work/project-a/.wt/feat")
    is Some(wt_a) else {
    fail("workspace fixtures invalid")
  }
  let a1 = local_ctx("chat-1", @interop.WorkspaceRoot(root=proj_a))
  let a2 = local_ctx("chat-2", @interop.WorkspaceRoot(root=proj_a))
  let b1 = local_ctx("chat-3", @interop.WorkspaceRoot(root=proj_b))
  let wt = local_ctx(
    "chat-4",
    @interop.Worktree(project=proj_a, root=wt_a, name="feat"),
  )
  let scratch1 = local_ctx("s-1", @interop.Scratch(store=None, root=None))
  let scratch2 = local_ctx("s-2", @interop.Scratch(store=None, root=None))
  let cloud1 = Target::cloud(account="u1", session="c1", ready=true, epoch=1)
  let cloud2 = Target::cloud(account="u1", session="c2", ready=true, epoch=1)
  assert_true(a1.same_workspace(a2))
  assert_false(a1.same_workspace(b1))
  assert_false(a1.same_workspace(wt))
  assert_false(scratch1.same_workspace(scratch2))
  assert_false(cloud1.same_workspace(cloud2))
  assert_false(a1.same_workspace(cloud1))
}

///|
test "same-frame close and reopen re-focuses active tab via panel_op_seq" {
  let (ctx, _, _, emit) = command_fixture("refocus-seq")
  let (opened, _) = sync(emit, State::empty(), open_sync(ctx, op_seq=1))
  let initial_seq = opened.focus.unwrap().seq
  // Repeating Sync with the same op_seq does not bump focus.
  let (steady, _) = sync(emit, opened, open_sync(ctx, op_seq=1))
  assert_eq(steady.focus.unwrap().seq, initial_seq)
  // A close+reopen coalesced before Sync advances panel_op_seq while open
  // stays true, triggering a fresh focus request for the same tab.
  let (reopened, _) = sync(emit, steady, open_sync(ctx, op_seq=3))
  assert_true(reopened.focus.unwrap().seq > initial_seq)
  assert_eq(reopened.last_open_seq, 3)
}

///|
test "Props::sync_props excludes maximized, dark_mode, and font_scale from coordination" {
  let ctx = local_ctx("sync-props", @interop.Scratch(store=None, root=None))
  let base = Props(
    panel={ open: true, maximized: false, },
    panel_op_seq=1,
    target=ctx,
    dark_mode=false,
    font_scale=15,
  )
  let visual_changed = Props(
    panel={ open: true, maximized: true, },
    panel_op_seq=1,
    target=ctx,
    dark_mode=true,
    font_scale=18,
  )
  let closed = Props(
    panel={ open: false, maximized: false, },
    panel_op_seq=2,
    target=ctx,
    dark_mode=false,
    font_scale=15,
  )
  assert_true(base != visual_changed)
  assert_true(base.sync_props() == visual_changed.sync_props())
  assert_true(base.sync_props() != closed.sync_props())
}

///|
test "background workspace tab exit before Sync does not close an empty foreground workspace panel" {
  guard @resource.of_path(@interop.ChannelId::Local, "/work/ws-a") is Some(ws_a) &&
    @resource.of_path(@interop.ChannelId::Local, "/work/ws-b") is Some(ws_b) else {
    fail("workspace fixtures invalid")
  }
  let ctx_a = local_ctx("chat-a", @interop.WorkspaceRoot(root=ws_a))
  let ctx_b = local_ctx("chat-b", @interop.WorkspaceRoot(root=ws_b))
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let (callbacks, rec) = recorded_callbacks()
  let input_a = open_sync(ctx_a, op_seq=1)
  let (opened_a, _) = sync(emit, State::empty(), input_a)
  let key_a = opened_a.tabs[0].key
  let (_, ready_a) = update(
    emit,
    callbacks,
    EmulatorReady(key=key_a, cols=80, rows=24),
    opened_a,
    input_a,
  )
  let (_, running_a) = update(
    emit,
    callbacks,
    Opened(key=key_a, session=test_session(ctx_a.channel, "pty-a")),
    ready_a,
    input_a,
  )
  // User switches to empty workspace B (op_seq=2); before B's Sync runs, A's
  // shell exits. B's panel must NOT be closed.
  let input_b = open_sync(ctx_b, op_seq=2)
  let (_, after_a_exit) = update(
    emit,
    callbacks,
    SessionExited(channel=ctx_a.channel, transport=None, id="pty-a", code=0),
    running_a,
    input_b,
  )
  assert_true(rec.panel_actions.is_empty())
  assert_true(after_a_exit.closing_panel is None)
  // Subsequent Sync opens B's first shell normally.
  let (synced_b, _) = sync(emit, after_a_exit, input_b)
  assert_eq(synced_b.tabs.length(), 1)
}

///|
test "deferred RunCommand after workspace change before Sync preserves composer focus" {
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let (callbacks, _) = recorded_callbacks()
  let old_ctx = Target::cloud(account="u1", session="old", ready=true, epoch=1)
  let new_ctx = Target::cloud(
    account="u1",
    session="created",
    ready=true,
    epoch=1,
  )
  let (opened_old, _) = sync(emit, State::empty(), open_sync(old_ctx, op_seq=1))
  assert_eq(opened_old.last_open_seq, 1)
  // Workspace switches to `created` (op_seq=2) and `RunCommand` lands before
  // `Sync`. Composer focus must remain intact both now and after `Sync`.
  let input_new = open_sync(new_ctx, op_seq=2)
  let (_, launched) = update(
    emit,
    callbacks,
    External(Command::run_command(target=new_ctx, shell="s1", command="pwd")),
    opened_old,
    input_new,
  )
  assert_true(launched.focus is None)
  assert_eq(launched.last_open_seq, 2)
  let (synced, _) = sync(emit, launched, input_new)
  assert_true(synced.focus is None)
}

///|
test "deferred RunCommand for a background sibling chat in the same project does not replace the active tab" {
  guard @resource.of_path(@interop.ChannelId::Local, "/work/shared-proj")
    is Some(proj) else {
    fail("workspace fixture invalid")
  }
  let ctx_a = local_ctx("chat-a", @interop.WorkspaceRoot(root=proj))
  let ctx_b = local_ctx("chat-b", @interop.WorkspaceRoot(root=proj))
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let (callbacks, _) = recorded_callbacks()
  let input_b = open_sync(ctx_b, op_seq=1)
  let (opened_b, _) = sync(emit, State::empty(), input_b)
  let shell_key = opened_b.tabs[0].key
  assert_eq(opened_b.shown, Some(shell_key))
  // A deferred `!` command belonging to sibling `chat-a` arrives while `chat-b`
  // is on screen in the same project. It joins the group quietly without
  // displacing `chat-b`'s active shell tab.
  let (_, after_bg_cmd) = update(
    emit,
    callbacks,
    External(Command::run_command(target=ctx_a, shell="s-bg", command="ls")),
    opened_b,
    input_b,
  )
  assert_eq(after_bg_cmd.tabs.length(), 2)
  assert_eq(after_bg_cmd.shown, Some(shell_key))
  assert_eq(after_bg_cmd.active_tab(ctx_b).map(tab => tab.key), Some(shell_key))
  // Even when `target` still equals `input.target` (e.g. root has selected an
  // unloaded conversation while `active_session` has not caught up yet),
  // `on_screen=false` keeps the command out of the foreground slot.
  let (_, after_nav_cmd) = update(
    emit,
    callbacks,
    External(
      Command::run_command(
        target=ctx_b,
        shell="s-pending-nav",
        command="pwd",
        on_screen=false,
      ),
    ),
    after_bg_cmd,
    input_b,
  )
  assert_eq(after_nav_cmd.tabs.length(), 3)
  assert_eq(after_nav_cmd.shown, Some(shell_key))
  assert_eq(
    after_nav_cmd.active_tab(ctx_b).map(tab => tab.key),
    Some(shell_key),
  )
}

///|
test "background command retirement before Sync preserves pending reopen focus" {
  guard @resource.of_path(@interop.ChannelId::Local, "/work/fg") is Some(ws_fg) &&
    @resource.of_path(@interop.ChannelId::Local, "/work/bg") is Some(ws_bg) else {
    fail("workspace fixtures invalid")
  }
  let ctx_fg = local_ctx("chat-fg", @interop.WorkspaceRoot(root=ws_fg))
  let ctx_bg = local_ctx("chat-bg", @interop.WorkspaceRoot(root=ws_bg))
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let (callbacks, _) = recorded_callbacks()
  let (opened_fg, _) = sync(emit, State::empty(), open_sync(ctx_fg, op_seq=1))
  let fg_key = opened_fg.tabs[0].key
  let (_, with_bg_cmd) = update(
    emit,
    callbacks,
    External(
      Command::run_command(
        target=ctx_bg,
        shell="s-bg-done",
        command="true",
        on_screen=false,
      ),
    ),
    opened_fg,
    open_sync(ctx_fg, op_seq=1),
  )
  // User closes the panel (op_seq=2), then reopens it (op_seq=3).
  let (closed_fg, _) = sync(emit, with_bg_cmd, closed_sync(ctx_fg, op_seq=2))
  assert_true(closed_fg.shown is None)
  assert_true(closed_fg.focus is None)
  // Before Sync runs for op_seq=3, the background command finishes and retires.
  let reopen_input = open_sync(ctx_fg, op_seq=3)
  let (_, after_bg_retire) = update(
    emit,
    callbacks,
    CommandFinished(
      shell="s-bg-done",
      exit_code=Some(0),
      output="",
      truncated=false,
    ),
    closed_fg,
    reopen_input,
  )
  assert_true(after_bg_retire.shown is None)
  assert_eq(after_bg_retire.last_open_seq, 1)
  // Sync now focuses the reopened shell.
  let (_, focused) = update(
    emit,
    callbacks,
    External(Command::sync()),
    after_bg_retire,
    reopen_input,
  )
  assert_eq(focused.shown, Some(fg_key))
  assert_true(focused.focus is Some({ key, .. }) && key == fg_key)
}

///|
test "retiring a shown command from workspace A after switching to B preserves B's focus handoff" {
  guard @resource.of_path(@interop.ChannelId::Local, "/work/ws-a") is Some(ws_a) &&
    @resource.of_path(@interop.ChannelId::Local, "/work/ws-b") is Some(ws_b) else {
    fail("workspace fixtures invalid")
  }
  let ctx_a = local_ctx("chat-a", @interop.WorkspaceRoot(root=ws_a))
  let ctx_b = local_ctx("chat-b", @interop.WorkspaceRoot(root=ws_b))
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let (callbacks, _) = recorded_callbacks()
  // Open workspace B first so it has an existing shell tab, then switch to A
  // and run a foreground `!` command on A.
  let (opened_b, _) = sync(emit, State::empty(), open_sync(ctx_b, op_seq=1))
  let key_b = opened_b.tabs[0].key
  let input_a = open_sync(ctx_a, op_seq=2)
  let (opened_a, _) = sync(emit, opened_b, input_a)
  let (_, with_cmd_a) = update(
    emit,
    callbacks,
    External(Command::run_command(target=ctx_a, shell="s-a", command="ls")),
    opened_a,
    input_a,
  )
  assert_true(with_cmd_a.focus is None)
  // User switches back to B (op_seq=3). Before B's SyncNow executes, A's
  // displayed command finishes and retires.
  let input_b_next = open_sync(ctx_b, op_seq=3)
  let (_, after_retire) = update(
    emit,
    callbacks,
    CommandFinished(
      shell="s-a",
      exit_code=Some(0),
      output="ok",
      truncated=false,
    ),
    with_cmd_a,
    input_b_next,
  )
  assert_true(after_retire.shown is None)
  assert_eq(after_retire.last_open_seq, 2)
  // B's queued SyncNow then hands focus to B's shell tab.
  let (_, focused_b) = update(
    emit,
    callbacks,
    External(Command::sync()),
    after_retire,
    input_b_next,
  )
  assert_eq(focused_b.shown, Some(key_b))
  assert_true(focused_b.focus is Some({ key, .. }) && key == key_b)
}

///|
test "LinkClicked is fenced to the visible active tab of the current workspace" {
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let (callbacks, rec) = recorded_callbacks()
  guard @resource.of_path(@interop.ChannelId::Local, "/work/project")
    is Some(workspace) &&
    @resource.of_path(@interop.ChannelId::Local, "/work/other")
    is Some(other_workspace) else {
    fail("workspace fixtures invalid")
  }
  let ctx = local_ctx("link-fence", @interop.WorkspaceRoot(root=workspace))
  let input = open_sync(ctx, op_seq=1)
  let (state, _) = sync(emit, State::empty(), input)
  let first_key = state.tabs[0].key
  let click_first = LinkClicked(key=first_key, url="https://example.com/docs")

  // Active visible tab forwards to on_link.
  let (_, _) = update(emit, callbacks, click_first, state, input)
  assert_eq(rec.links, ["https://example.com/docs"])

  // Opening a second tab makes the first tab inactive; stale clicks drop.
  let (_, two_tabs) = update(emit, callbacks, NewTerminal, state, input)
  let (_, _) = update(emit, callbacks, click_first, two_tabs, input)
  assert_eq(rec.links.length(), 1)

  // Hiding the terminal panel suppresses stale link clicks.
  let (_, _) = update(emit, callbacks, click_first, state, closed_sync(ctx))
  assert_eq(rec.links.length(), 1)

  // Closing the last tab suppresses clicks while the panel close is in flight.
  let closing_state = {
    ..state,
    closing_panel: Some({
      group: state.tabs[0].workspace,
      op_seq: input.panel_op_seq,
    }),
  }
  let (_, _) = update(emit, callbacks, click_first, closing_state, input)
  assert_eq(rec.links.length(), 1)

  // Switching to another workspace suppresses clicks from the previous workspace.
  let other_ctx = local_ctx(
    "other-session",
    @interop.WorkspaceRoot(root=other_workspace),
  )
  let (_, _) = update(
    emit,
    callbacks,
    click_first,
    state,
    open_sync(other_ctx, op_seq=2),
  )
  assert_eq(rec.links.length(), 1)
}
