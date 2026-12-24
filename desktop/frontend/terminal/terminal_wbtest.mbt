///|
/// A connected local conversation at `placement`, in the light scheme: the
/// context most cases below start from.
fn test_session(connection : Connection, id : String) -> @pty.Session {
  @pty.Session::for_test(connection~, id~)
}

///|
fn local_ctx(session : String, placement : @interop.CheckoutPlacement) -> Ctx {
  {
    host_name: None,
    connection_notice: None,
    channel: Host(@interop.ChannelId::Local),
    session,
    placement: Some(placement),
    dark_mode: false,
    connected: true,
  }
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
  let (_, state) = update(emit, ToggleTerminal, State::empty(), ctx)
  guard state.tabs.get(0) is Some(tab) else {
    fail("terminal tab was not opened")
  }
  assert_eq(tab.workspace_label, "project")
}

///|
test "an exit before the open reply cannot revive a dead terminal" {
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  guard @resource.of_path(@interop.ChannelId::Local, "/work/project")
    is Some(workspace) else {
    fail("workspace resource fixture was invalid")
  }
  let ctx = local_ctx("exit-race", @interop.WorkspaceRoot(root=workspace))
  let (_, opening) = update(emit, ToggleTerminal, State::empty(), ctx)
  let key = opening.tabs[0].key
  let (_, opening) = update(
    emit,
    EmulatorReady(key~, cols=80, rows=24),
    opening,
    ctx,
  )
  let terminal_id = "terminal-exit-race"
  let (_, exited) = update(
    emit,
    SessionExited(
      channel=Host(@interop.ChannelId::Local),
      transport=None,
      id=terminal_id,
      code=0,
    ),
    opening,
    ctx,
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
    Opened(
      key~,
      session=test_session(Host(@interop.ChannelId::Local), terminal_id),
    ),
    exited,
    ctx,
  )
  assert_true(replied.tabs.is_empty())
  assert_true(!replied.exited_before_open.contains(expected_early))
  assert_true(!replied.open)
}

///|
test "targeted focus requests follow explicit reveals and never steal composer focus" {
  let (ctx, input, _, emit) = command_fixture("focus-rules")
  // Opening an interactive shell targets it for focus.
  let (_, shell_open) = update(emit, ToggleTerminal, State::empty(), ctx)
  let shell_key = shell_open.tabs[0].key
  guard shell_open.focus is Some({ key: focus_key, seq: seq_a, }) else {
    fail("expected initial shell focus request")
  }
  assert_eq(focus_key, shell_key)
  // Running a foreground `!` command invalidates any unconsumed shell focus
  // request so automatic command retirement can never steal composer focus.
  let cmd_state = start_command(shell_open, emit, input, "s-1", "ls")
  let cmd_key = cmd_state.tabs[1].key
  assert_true(cmd_state.focus is None)
  assert_eq(cmd_state.shown, Some(cmd_key))
  // Revealing a specific command by id selects and focuses its exact tab key.
  let cmd_state_2 = start_command(cmd_state, emit, input, "s-2", "pwd")
  let cmd_key_2 = cmd_state_2.tabs[2].key
  let (_, revealed_1) = update(
    emit,
    RevealCommand(shell="s-1"),
    cmd_state_2,
    ctx,
  )
  assert_eq(revealed_1.shown, Some(cmd_key))
  assert_true(revealed_1.focus is Some({ key, .. }) && key == cmd_key)
  let (_, revealed_2) = update(
    emit,
    RevealCommand(shell="s-2"),
    revealed_1,
    ctx,
  )
  assert_eq(revealed_2.shown, Some(cmd_key_2))
  assert_true(revealed_2.focus is Some({ key, .. }) && key == cmd_key_2)
  // Retiring the command automatically returns display to the shell without
  // issuing a focus request.
  let (_, retired) = update(
    emit,
    Notify(
      CommandFinished(
        shell="s-1",
        exit_code=Some(0),
        output="",
        truncated=false,
      ),
    ),
    cmd_state,
    ctx,
  )
  assert_eq(retired.shown, Some(shell_key))
  assert_true(retired.focus is None)
  let (synced, _) = sync(emit, retired, ctx)
  assert_true(synced.focus is None)
  // Opening a second shell focuses it with a fresh seq; closing the inactive
  // first shell leaves focus untouched.
  let (_, two) = update(emit, NewTerminal, synced, ctx)
  let second_key = two.tabs[1].key
  guard two.focus is Some({ key: second_focus_key, seq: seq_b, }) else {
    fail("expected focus on second shell")
  }
  assert_eq(second_focus_key, second_key)
  assert_true(seq_b > seq_a)
  let (_, closed_inactive) = update(emit, TabClosed(key=shell_key), two, ctx)
  assert_true(closed_inactive.focus == two.focus)
  // Opening a third shell and closing it (active) hands focus back to second.
  let (_, with_third) = update(emit, NewTerminal, closed_inactive, ctx)
  let third_key = with_third.tabs[1].key
  let (_, closed_active) = update(
    emit,
    TabClosed(key=third_key),
    with_third,
    ctx,
  )
  assert_true(
    closed_active.focus is Some({ key, seq, }) &&
    key == second_key &&
    seq > with_third.next_focus_seq,
  )
  // RevealCommand for an already-retired command opens panel without focusing
  // an unrelated fallback shell.
  let (_, hidden) = update(emit, ToggleTerminal, closed_active, ctx)
  let (_, revealed_missing) = update(
    emit,
    RevealCommand(shell="already-gone"),
    hidden,
    ctx,
  )
  assert_true(revealed_missing.open)
  assert_true(revealed_missing.focus is None)
  let (synced_missing, _) = sync(emit, revealed_missing, ctx)
  assert_true(synced_missing.focus is None)
  // open_terminal on screen reuses existing tab and requests focus.
  let (_, reused) = synced_missing.open_terminal(input.ctx)
  assert_true(reused.focus is Some({ key, .. }) && key == second_key)
}

///|
test "terminal UUIDs route independently of the focused device" {
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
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
  let remote_ctx : Ctx = {
    ..local_ctx,
    channel: Host(remote),
    placement: Some(@interop.WorkspaceRoot(root=remote_workspace)),
  }
  let (_, local_opening) = update(
    emit,
    ToggleTerminal,
    State::empty(),
    local_ctx,
  )
  let local_key = local_opening.tabs[0].key
  let (_, local_opening) = update(
    emit,
    EmulatorReady(key=local_key, cols=80, rows=24),
    local_opening,
    local_ctx,
  )
  let local_id = "terminal-local"
  let (_, local_running) = update(
    emit,
    Opened(
      key=local_key,
      session=test_session(Host(@interop.ChannelId::Local), local_id),
    ),
    local_opening,
    local_ctx,
  )
  let (_, both_opening) = update(emit, NewTerminal, local_running, remote_ctx)
  let remote_key = both_opening.tabs[1].key
  let (_, both_opening) = update(
    emit,
    EmulatorReady(key=remote_key, cols=80, rows=24),
    both_opening,
    remote_ctx,
  )
  let remote_id = "terminal-remote"
  let (_, both_running) = update(
    emit,
    Opened(key=remote_key, session=test_session(Host(remote), remote_id)),
    both_opening,
    remote_ctx,
  )
  inspect(both_running.tabs.length(), content="2")
  let (_, remote_exited) = update(
    emit,
    SessionExited(channel=Host(remote), transport=None, id=remote_id, code=0),
    both_running,
    remote_ctx,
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
    open: true,
    maximized: false,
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
    live_channels: [Host(local_channel), Host(remote)],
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
  let disconnected_ctx : Ctx = {
    host_name: None,
    connection_notice: None,
    channel: Host(remote),
    session: "reconnect",
    placement: Some(@interop.Scratch(root=Some(scratch_root))),
    dark_mode: false,
    connected: false,
  }
  let (_, opened) = update(
    emit,
    ToggleTerminal,
    State::empty(),
    disconnected_ctx,
  )
  assert_true(opened.open)
  assert_true(opened.tabs.is_empty())
  let (still_waiting, _) = sync(emit, opened, disconnected_ctx)
  assert_true(still_waiting.tabs.is_empty())
  let (reconnected, _) = sync(emit, still_waiting, {
    ..disconnected_ctx,
    connected: true,
  })
  inspect(reconnected.tabs.length(), content="1")
  assert_true(
    reconnected.tabs[0].workspace
    is Scratch(@interop.ChannelId::Remote("device-1"), "reconnect"),
  )
}

///|
test "a missing checkout refuses new PTYs and retires only its conversation" {
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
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
  let (_, opening) = update(emit, ToggleTerminal, State::empty(), ctx)
  let opening_key = opening.tabs[0].key
  let (_, opening) = update(
    emit,
    EmulatorReady(key=opening_key, cols=80, rows=24),
    opening,
    ctx,
  )
  let (_, running) = update(
    emit,
    Opened(
      key=opening_key,
      session=test_session(Host(@interop.ChannelId::Local), "terminal-missing"),
    ),
    opening,
    ctx,
  )
  let other_ctx = {
    ..ctx,
    session: "other",
    placement: Some(@interop.WorkspaceRoot(root=workspace)),
  }
  let (_, other_opening) = update(emit, NewTerminal, running, other_ctx)
  let other_key = other_opening.tabs[1].key
  let (_, other_opening) = update(
    emit,
    EmulatorReady(key=other_key, cols=80, rows=24),
    other_opening,
    other_ctx,
  )
  let (_, both_running) = update(
    emit,
    Opened(
      key=other_key,
      session=test_session(Host(@interop.ChannelId::Local), "terminal-other"),
    ),
    other_opening,
    other_ctx,
  )
  let missing_ctx = {
    ..ctx,
    placement: Some(@interop.MissingWorktree(project=workspace, name="wt")),
  }
  let (retired, _) = sync(emit, both_running, missing_ctx)
  assert_eq(retired.tabs.length(), 1)
  assert_eq(retired.tabs[0].session, "other")
  assert_true(retired.shown is None)
  let (still_retired, _) = sync(emit, retired, missing_ctx)
  assert_true(still_retired == retired)
  let empty = State::empty()
  let (_, toggle_refused) = update(emit, ToggleTerminal, empty, missing_ctx)
  let (_, new_refused) = update(emit, NewTerminal, empty, missing_ctx)
  assert_true(toggle_refused == empty)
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
  let (_, main_opening) = update(emit, ToggleTerminal, State::empty(), main)
  let worktree = {
    ..main,
    session: "worktree-chat",
    placement: Some(
      @interop.Worktree(project=workspace, name="wt-1", root=worktree_root),
    ),
  }
  // The panel is already open, but the worktree group is empty, so sync must
  // create a second tab rather than reveal the main checkout's tab.
  let (separated, _) = sync(emit, main_opening, worktree)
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
  guard @resource.of_path(@interop.ChannelId::Local, "/work/project")
    is Some(workspace) &&
    @resource.of_path(@interop.ChannelId::Local, "/work/worktrees/wt-1")
    is Some(worktree_root) else {
    fail("workspace resource fixture was invalid")
  }
  let main = local_ctx("main-chat", @interop.WorkspaceRoot(root=workspace))
  let (_, project_opening) = update(emit, ToggleTerminal, State::empty(), main)
  let unresolved : Ctx = { ..main, session: "restored-chat", placement: None, }
  // The existing project tab stays alive for its owner, but the restored
  // conversation cannot see it or create another tab under the same key.
  let (waiting, _) = sync(emit, project_opening, unresolved)
  assert_eq(waiting.tabs.length(), 1)
  assert_true(waiting.shown is None)
  let empty = State::empty()
  let (_, toggle_refused) = update(emit, ToggleTerminal, empty, unresolved)
  let (_, new_refused) = update(emit, NewTerminal, waiting, unresolved)
  assert_true(toggle_refused == empty)
  assert_true(new_refused == waiting)
  // Once the list identifies the worktree, the already-open panel creates a
  // correctly isolated worktree tab instead of migrating the project tab.
  let resolved = {
    ..unresolved,
    placement: Some(
      @interop.Worktree(project=workspace, name="wt-1", root=worktree_root),
    ),
  }
  let (separated, _) = sync(emit, waiting, resolved)
  assert_eq(separated.tabs.length(), 2)
  assert_true(
    separated.tabs[1].workspace ==
    Worktree(@interop.ChannelId::Local, workspace, "wt-1"),
  )
}

///|
/// A workspace ready to host a terminal, and an emitter that records what
/// the panel dispatches.
fn command_fixture(
  session : String,
) -> (Ctx, Input, Array[Msg], @cmd.Emit[Msg]) {
  guard @resource.of_path(@interop.ChannelId::Local, "/work/project")
    is Some(workspace) else {
    abort("workspace resource fixture was invalid")
  }
  let ctx = local_ctx(session, @interop.WorkspaceRoot(root=workspace))
  let input = Input(
    ctx~,
    live_channels=[@interop.ChannelId::Local],
    has_devices=true,
  )
  let sent : Array[Msg] = []
  let emit : @cmd.Emit[Msg] = @cmd.Emit(msg => {
    sent.push(msg)
    @cmd.none
  })
  (ctx, input, sent, emit)
}

///|
fn start_command(
  state : State,
  emit : @cmd.Emit[Msg],
  input : Input,
  shell : String,
  command : String,
) -> State {
  guard state.run_command(emit, input.ctx, shell~, command~, on_screen=true)
    is CommandStarted(_, started) else {
    abort("the command tab was not opened")
  }
  started
}

///|
test "a ! command gets its own tab without opening the panel" {
  let (ctx, input, _, emit) = command_fixture("run-command")
  let state = start_command(State::empty(), emit, input, "s-1", "moon test")
  assert_false(state.open)
  guard state.tabs is [tab] else { fail("expected exactly one tab") }
  assert_true(tab.phase is Waiting)
  assert_true(tab.command is Some({ shell: "s-1", text: "moon test", }))
  // It is the tab the panel shows once the user opens it.
  let (_, revealed) = update(emit, RevealCommand(shell="s-1"), state, ctx)
  assert_true(revealed.open)
  assert_true(revealed.active_tab(ctx) is Some({ key, .. }) && key == tab.key)
  // An open panel stays open.
  let opened = { ..State::empty(), open: true, }
  assert_true(start_command(opened, emit, input, "s-2", "ls").open)
}

///|
test "a ! command cannot run where no terminal can" {
  let (ctx, _, _, emit) = command_fixture("no-terminal")
  let away = { ..ctx, connected: false, }
  assert_true(
    State::empty().run_command(
      emit,
      away,
      shell="s-1",
      command="ls",
      on_screen=true,
    )
    is CommandUnavailable,
  )
  // A placement still loading is worth asking again; nothing else is.
  let unplaced = { ..ctx, placement: None, }
  assert_true(
    State::empty().run_command(
      emit,
      unplaced,
      shell="s-1",
      command="ls",
      on_screen=true,
    )
    is CommandUnresolved,
  )
}

///|
test "a command tab waits for its report after exit, then retires" {
  let (ctx, input, _, emit) = command_fixture("exit-command")
  let opening = start_command(State::empty(), emit, input, "s-1", "ls")
  let key = opening.tabs[0].key
  let (_, opening) = update(
    emit,
    EmulatorReady(key~, cols=80, rows=24),
    opening,
    ctx,
  )
  let (_, running) = update(
    emit,
    Opened(key~, session=test_session(Host(@interop.ChannelId::Local), "pty-1")),
    opening,
    ctx,
  )
  assert_true(running.tabs[0].phase is Running(_))
  let (_, exited) = update(
    emit,
    SessionExited(
      channel=Host(@interop.ChannelId::Local),
      transport=None,
      id="pty-1",
      code=2,
    ),
    running,
    ctx,
  )
  // Still there: the report has to read its screen first.
  guard exited.tabs is [tab] else { fail("the exited tab was dropped") }
  assert_true(tab.phase is Exited(code=2))
  // Late input pause events are ignored once the session exited.
  let (_, after_pause) = update(
    emit,
    InputPaused(key~, session_id=Some("pty-1"), failure=ConnectionLost),
    exited,
    ctx,
  )
  assert_true(after_pause == exited)
  let (_, reported) = update(
    emit,
    Notify(
      CommandFinished(
        shell="s-1",
        exit_code=Some(2),
        output="",
        truncated=false,
      ),
    ),
    exited,
    ctx,
  )
  assert_true(reported.tabs.is_empty())
}

///|
test "a quick command that exits before its open reply still reports" {
  let (ctx, input, _, emit) = command_fixture("quick-command")
  let opening = start_command(State::empty(), emit, input, "s-1", "true")
  let key = opening.tabs[0].key
  let (_, opening) = update(
    emit,
    EmulatorReady(key~, cols=80, rows=24),
    opening,
    ctx,
  )
  let (_, early) = update(
    emit,
    SessionExited(
      channel=Host(@interop.ChannelId::Local),
      transport=None,
      id="pty-quick",
      code=0,
    ),
    opening,
    ctx,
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
    Opened(
      key~,
      session=test_session(Host(@interop.ChannelId::Local), "pty-quick"),
    ),
    early,
    ctx,
  )
  guard replied.tabs is [tab] else { fail("the command tab was dropped") }
  assert_true(tab.phase is Exited(code=0))
  assert_true(replied.exited_before_open.is_empty())
}

///|
test "a command whose session cannot open is handed back" {
  let (ctx, input, sent, emit) = command_fixture("failed-command")
  let opening = start_command(State::empty(), emit, input, "s-1", "ls")
  let key = opening.tabs[0].key
  let (_, failed) = update(
    emit,
    OpenFailed(key~, message="no workspace", uncertain=false),
    opening,
    ctx,
  )
  assert_true(failed.tabs.is_empty())
  assert_true(
    sent is [.., Notify(CommandNotStarted(shell="s-1", message="no workspace"))],
  )
}

///|
test "a command whose open reply is uncertain reports cancelled instead of restoring draft" {
  let (ctx, input, sent, emit) = command_fixture("uncertain-command")
  let opening = start_command(State::empty(), emit, input, "s-u", "deploy")
  let key = opening.tabs[0].key
  let (_, failed) = update(
    emit,
    OpenFailed(key~, message="malformed reply", uncertain=true),
    opening,
    ctx,
  )
  assert_true(failed.tabs.is_empty())
  assert_false(sent.any(msg => msg is Notify(CommandNotStarted(..))))
  assert_true(
    sent
    is [
      ..,
      Notify(
        CommandFinished(shell="s-u", exit_code=None, output="", truncated=true),
      ),
    ],
  )
}

///|
test "only a command tab still running owes a report when torn down" {
  let (ctx, input, _, emit) = command_fixture("abandoned-command")
  let opening = start_command(State::empty(), emit, input, "s-1", "sleep 9")
  let tab = opening.tabs[0]
  assert_true(tab.abandoned(emit) is Some(_))
  assert_true(
    { ..tab, phase: Running(test_session(ctx.channel, "pty-ab")), }.abandoned(
      emit,
    )
    is Some(_),
  )
  assert_true({ ..tab, phase: Exited(code=0), }.abandoned(emit) is None)
  assert_true({ ..tab, command: None, }.abandoned(emit) is None)
  // Closing it retires the tab like any other.
  let (_, closed) = update(emit, TabClosed(key=tab.key), opening, ctx)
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
  let (_, input, _, emit) = command_fixture("background-command")
  let opening = start_command(State::empty(), emit, input, "s-1", "moon test")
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
  let (ctx, input, _, emit) = command_fixture("off-screen-command")
  // The user's own shell is on screen in the open panel.
  let (_, shell) = update(emit, ToggleTerminal, State::empty(), ctx)
  let shown = shell.shown
  guard shell.run_command(
      emit,
      input.ctx,
      shell="s-1",
      command="moon test",
      on_screen=false,
    )
    is CommandStarted(_, started) else {
    fail("the command tab was not opened")
  }
  assert_eq(started.tabs.length(), 2)
  assert_true(started.shown == shown)
  // The group's remembered tab is still the shell.
  assert_true(started.active_tab(ctx) is Some({ command: None, .. }))
}

///|
test "readiness replays when returning from unresolved placement and never leaks across workspaces" {
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  guard @resource.of_path(@interop.ChannelId::Local, "/work/a") is Some(ws_a) &&
    @resource.of_path(@interop.ChannelId::Local, "/work/c") is Some(ws_c) else {
    fail("invalid workspace fixtures")
  }
  let ctx_a = local_ctx("chat-a", @interop.WorkspaceRoot(root=ws_a))
  let ctx_b = { ..ctx_a, session: "chat-b", placement: None, }
  let ctx_c = local_ctx("chat-c", @interop.WorkspaceRoot(root=ws_c))
  // Ordering 1: Open A -> unresolved B -> EmulatorReady A -> ready C -> return A.
  let (_, opened_a) = update(emit, ToggleTerminal, State::empty(), ctx_a)
  let key_a = opened_a.tabs[0].key
  let (parked, _) = sync(emit, opened_a, ctx_b)
  let (_, recorded) = update(
    emit,
    EmulatorReady(key=key_a, cols=100, rows=30),
    parked,
    ctx_b,
  )
  assert_true(recorded.tabs[0].phase is Waiting)
  assert_eq(recorded.tabs[0].size, Some({ cols: 100, rows: 30, }))
  let (at_c, _) = sync(emit, recorded, ctx_c)
  assert_true(at_c.tabs[0].phase is Waiting)
  let (back_at_a, _) = sync(emit, at_c, ctx_a)
  assert_true(
    back_at_a.tabs[0].phase is Opening(sent_size={ cols: 100, rows: 30, }),
  )

  // Ordering 2: Open A -> unresolved B -> ready C -> EmulatorReady A -> return A.
  let (_, opened_a2) = update(emit, ToggleTerminal, State::empty(), ctx_a)
  let key_a2 = opened_a2.tabs[0].key
  let (parked2, _) = sync(emit, opened_a2, ctx_b)
  let (at_c2, _) = sync(emit, parked2, ctx_c)
  let (_, ready_while_at_c) = update(
    emit,
    EmulatorReady(key=key_a2, cols=90, rows=28),
    at_c2,
    ctx_c,
  )
  assert_true(ready_while_at_c.tabs[0].phase is Waiting)
  assert_eq(ready_while_at_c.tabs[0].size, Some({ cols: 90, rows: 28, }))
  let (back_at_a2, _) = sync(emit, ready_while_at_c, ctx_a)
  assert_true(
    back_at_a2.tabs[0].phase is Opening(sent_size={ cols: 90, rows: 28, }),
  )
}

///|
test "pre-open resizes update tab size independently of sent_size" {
  let (ctx, _, _, emit) = command_fixture("pre-open-resize")
  let (_, state) = update(emit, ToggleTerminal, State::empty(), ctx)
  let key = state.tabs[0].key
  let (_, state) = update(
    emit,
    EmulatorReady(key~, cols=80, rows=24),
    state,
    ctx,
  )
  assert_true(state.tabs[0].phase is Opening(sent_size={ cols: 80, rows: 24, }))
  let (_, resized) = update(
    emit,
    ViewportResized(key~, cols=120, rows=40),
    state,
    ctx,
  )
  assert_eq(resized.tabs[0].size, Some({ cols: 120, rows: 40, }))
  assert_true(
    resized.tabs[0].phase is Opening(sent_size={ cols: 80, rows: 24, }),
  )
  let (_, running) = update(
    emit,
    Opened(key~, session=test_session(ctx.channel, "pty-1")),
    resized,
    ctx,
  )
  assert_true(running.tabs[0].phase is Running(_))
  assert_eq(running.tabs[0].size, Some({ cols: 120, rows: 40, }))
}

///|
test "closing Opening tab ignores late OpenFailed and prunes obsolete early exits" {
  let (ctx, input, sent, emit) = command_fixture("late-open-fail")
  let opening = start_command(State::empty(), emit, input, "s-1", "sleep 5")
  let key = opening.tabs[0].key
  let (_, opening) = update(
    emit,
    EmulatorReady(key~, cols=80, rows=24),
    opening,
    ctx,
  )
  // Inject an unrelated early exit while this open is pending.
  let (_, with_early) = update(
    emit,
    SessionExited(
      channel=ctx.channel,
      transport=None,
      id="unrelated-pty",
      code=0,
    ),
    opening,
    ctx,
  )
  assert_eq(with_early.exited_before_open.length(), 1)
  // User closes the opening command tab; obsolete early exits are pruned.
  let (_, closed) = update(emit, TabClosed(key~), with_early, ctx)
  assert_true(closed.tabs.is_empty())
  assert_true(closed.exited_before_open.is_empty())
  // Late OpenFailed must not emit CommandNotStarted.
  let (_, after_fail) = update(
    emit,
    OpenFailed(key~, message="late failure", uncertain=false),
    closed,
    ctx,
  )
  assert_true(after_fail == closed)
  assert_false(sent.any(msg => msg is Notify(CommandNotStarted(..))))
}

///|
test "OpenFailed is accepted in TabOpening(false) and ignored once TabRunning" {
  let (ctx, input, sent, emit) = command_fixture("open-fail-guard")
  let cmd_opening = start_command(State::empty(), emit, input, "s-load", "ls")
  let cmd_key = cmd_opening.tabs[0].key
  let (_, failed) = update(
    emit,
    OpenFailed(
      key=cmd_key,
      message="xterm bundle is unavailable",
      uncertain=false,
    ),
    cmd_opening,
    ctx,
  )
  assert_true(failed.tabs.is_empty())
  assert_true(
    sent
    is [
      ..,
      Notify(
        CommandNotStarted(shell="s-load", message="xterm bundle is unavailable"),
      ),
    ],
  )
  let (_, shell) = update(emit, ToggleTerminal, State::empty(), ctx)
  let shell_key = shell.tabs[0].key
  let (_, shell) = update(
    emit,
    EmulatorReady(key=shell_key, cols=80, rows=24),
    shell,
    ctx,
  )
  let (_, running) = update(
    emit,
    Opened(key=shell_key, session=test_session(ctx.channel, "pty-run")),
    shell,
    ctx,
  )
  let (_, after_late_fail) = update(
    emit,
    OpenFailed(key=shell_key, message="stale", uncertain=false),
    running,
    ctx,
  )
  assert_true(after_late_fail == running)
}

///|
test "PanelViewState stays equal across ViewportResized and changes on InputPaused" {
  let (ctx, input, _, emit) = command_fixture("panel-view-memo")
  let (_, opened, _) = State::empty().handle(emit, Msg::toggle(), input)
  let key = opened.tabs[0].key
  let opening_view = opened.panel_view_state(ctx)
  let (_, ready, _) = opened.handle(
    emit,
    EmulatorReady(key~, cols=80, rows=24),
    input,
  )
  assert_true(ready.panel_view_state(ctx) == opening_view)
  let (_, running, _) = ready.handle(
    emit,
    Opened(key~, session=test_session(ctx.channel, "pty-memo")),
    input,
  )
  let before = running.panel_view_state(ctx)
  let (_, resized, _) = running.handle(
    emit,
    ViewportResized(key~, cols=120, rows=40),
    input,
  )
  assert_true(resized != running)
  assert_true(resized.panel_view_state(ctx) == before)
  let (_, paused, _) = resized.handle(
    emit,
    InputPaused(
      key~,
      session_id=Some("pty-memo"),
      failure=WriteFailed("broken pipe"),
    ),
    input,
  )
  assert_true(paused.panel_view_state(ctx) != before)
}

///|
test "State::handle surfaces narrowed boundary Events and Msg::requests_open classifies opens" {
  let (_, input, _, emit) = command_fixture("handle-events")
  assert_true(Msg::toggle().requests_open(currently_open=false))
  assert_false(Msg::toggle().requests_open(currently_open=true))
  assert_true(Msg::NewTerminal.requests_open(currently_open=true))
  assert_false(Msg::close_active().requests_open(currently_open=false))
  let started = start_command(State::empty(), emit, input, "s-evt", "echo hi")
  let (_, retired, finish_event) = started.handle(
    emit,
    Notify(
      CommandFinished(
        shell="s-evt",
        exit_code=Some(0),
        output="hi",
        truncated=false,
      ),
    ),
    input,
  )
  assert_true(retired.tabs.is_empty())
  assert_true(
    finish_event
    is Some(
      CommandFinished(
        shell="s-evt",
        exit_code=Some(0),
        output="hi",
        truncated=false,
      ),
    ),
  )
}

///|
test "LinkClicked is fenced to the visible active tab of the current workspace" {
  let (ctx, input, _, emit) = command_fixture("link-fence")
  let (_, state) = update(emit, ToggleTerminal, State::empty(), ctx)
  let first_key = state.tabs[0].key
  let click_first = LinkClicked(
    key=first_key,
    url="file:///work/project/src/main.mbt:10",
  )
  assert_true(click_first.is_link_activation())
  assert_false(ToggleTerminal.is_link_activation())

  // Active visible tab emits LinkActivated.
  let (_, _, active_event) = state.handle(emit, click_first, input)
  assert_true(
    active_event
    is Some(LinkActivated(url="file:///work/project/src/main.mbt:10")),
  )

  // Opening a second tab makes the first tab inactive; stale clicks on it drop.
  let (_, two_tabs) = update(emit, NewTerminal, state, ctx)
  let (_, _, stale_tab_event) = two_tabs.handle(emit, click_first, input)
  assert_true(stale_tab_event is None)

  // Hiding the terminal panel also suppresses stale link clicks.
  let (_, hidden) = update(emit, ToggleTerminal, state, ctx)
  let (_, _, hidden_event) = hidden.handle(emit, click_first, input)
  assert_true(hidden_event is None)

  // Switching to another workspace suppresses clicks from the previous workspace.
  guard @resource.of_path(@interop.ChannelId::Local, "/work/other")
    is Some(other_workspace) else {
    fail("other workspace fixture was invalid")
  }
  let other_input = Input(
    ctx=local_ctx("other-session", @interop.WorkspaceRoot(root=other_workspace)),
    live_channels=[@interop.ChannelId::Local],
    has_devices=true,
  )
  let (_, _, other_ws_event) = state.handle(emit, click_first, other_input)
  assert_true(other_ws_event is None)
}
