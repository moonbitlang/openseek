///|
test "CloseLastTab closes only when panel_op_seq matches and ignores stale requests" {
  let dispatch = test_dispatch()
  let (_, opened) = update(dispatch, ToggleTerminal, test_model())
  assert_true(opened.terminal_panel.open)
  let open_seq = opened.terminal_panel_op_seq
  // Stale op_seq is ignored.
  let (_, ignored) = update(
    dispatch,
    TerminalPanelAction(@terminal.CloseLastTab(op_seq=open_seq - 1)),
    opened,
  )
  assert_true(ignored.terminal_panel.open)
  // Matching op_seq closes the panel and preserves maximized preference.
  let (_, maximized) = update(
    dispatch,
    TerminalPanelAction(@terminal.ToggleMaximized),
    opened,
  )
  assert_true(maximized.terminal_panel.maximized)
  let (_, closed) = update(
    dispatch,
    TerminalPanelAction(@terminal.CloseLastTab(op_seq=open_seq)),
    maximized,
  )
  assert_false(closed.terminal_panel.open)
  assert_true(closed.terminal_panel.maximized)
}

///|
test "switching conversations in the same project keeps panel_op_seq while switching workspaces bumps it" {
  let dispatch = test_dispatch()
  let proj_a = @interop.ChannelId::Local.test_resource("/work/project-a")
  let proj_b = @interop.ChannelId::Local.test_resource("/work/project-b")
  let first : Conversation = {
    ..test_conversation(),
    session_id: "s-proj-a-1",
    checkout: project_checkout(proj_a),
    task: "keep",
  }
  let sibling : Conversation = { ..first, session_id: "s-proj-a-2", }
  let other : Conversation = {
    ..first,
    session_id: "s-proj-b-1",
    checkout: project_checkout(proj_b),
  }
  let model = {
    ..test_model().with_dev(dev => {
      dev
      .with_workspaces([proj_a, proj_b])
      .with_worktrees(proj_a, [], generation=1)
      .with_worktrees(proj_b, [], generation=1)
    }),
    conversations: [first, sibling, other],
    active_session: first.session_id,
  }
  let (_, opened) = update(dispatch, ToggleTerminal, model)
  let seq_initial = opened.terminal_panel_op_seq
  // Same project workspace -> panel_op_seq stays unchanged so composer focus
  // is not stolen.
  let (_, same_ws) = update(
    dispatch,
    OpenSessionIn(first.device, sibling.session_id, proj_a),
    opened,
  )
  assert_eq(same_ws.active_session, sibling.session_id)
  assert_eq(same_ws.terminal_panel_op_seq, seq_initial)
  // Different project workspace -> panel_op_seq advances to fence delayed
  // CloseLastTab requests from the previous workspace.
  let (_, diff_ws) = update(
    dispatch,
    OpenSessionIn(first.device, other.session_id, proj_b),
    same_ws,
  )
  assert_eq(diff_ws.active_session, other.session_id)
  assert_true(diff_ws.terminal_panel_op_seq > seq_initial)
}

///|
test "reconcile_terminal_lifecycle emits discrete disconnect_host, disconnect_cloud_account, and retire_session" {
  let commands : Array[@terminal.Command] = []
  let dispatch = @cmd.Emit(msg => {
    if msg is TerminalCommand(command) {
      commands.push(command)
    }
    @cmd.none
  })
  // 1. Opening the panel eagerly schedules Sync before paint; Host channel
  // loss emits disconnect_host once; staying offline does not repeat.
  let base = test_model()
  let host_channel = base.focused
  let (_, opened) = update(dispatch, ToggleTerminal, base)
  assert_true(commands == [@terminal.Command::sync()])
  commands.clear()
  let (_, dropped) = update(
    dispatch,
    FromDevice(host_channel, ChannelDown(websocket_epoch=0)),
    opened,
  )
  assert_true(
    commands ==
    [
      @terminal.Command::disconnect_host(channel=host_channel),
      @terminal.Command::sync(),
    ],
  )
  // Retained reconnecting device keeps the panel open.
  assert_true(dropped.terminal_panel.open)
  commands.clear()
  let (_, dropped_again) = update(
    dispatch,
    FromDevice(host_channel, ChannelDown(websocket_epoch=0)),
    dropped,
  )
  assert_true(commands.is_empty())
  assert_true(dropped_again.terminal_panel.open)
  // 2. Cloud sign-out emits disconnect_cloud_account and closes an open Cloud panel.
  commands.clear()
  let cloud_base = integrated_cloud_model()
  let prev_epoch = cloud_base.cloud.epoch
  let (_, cloud_open) = update(dispatch, ToggleTerminal, cloud_base)
  assert_true(cloud_open.terminal_panel.open)
  commands.clear()
  let (_, signed_out) = update(
    dispatch,
    AccountLoaded(cloud_open.account_epoch, Ok(None)),
    cloud_open,
  )
  assert_true(
    commands ==
    [
      @terminal.Command::disconnect_cloud_account(
        account="fixture-user",
        epoch=prev_epoch,
      ),
      @terminal.Command::sync(),
    ],
  )
  assert_false(signed_out.terminal_panel.open)
  // 3. Transitioning a Host conversation into MissingWorktree emits retire_session.
  commands.clear()
  let workspace = @interop.ChannelId::Local.test_resource("/proj")
  let wt_root = @interop.ChannelId::Local.test_resource("/proj/.worktrees/wt")
  let wt_row : WorktreeRow = {
    name: "wt",
    sessions: ["desktop-wt"],
    path: Some(wt_root),
    present: true,
  }
  let wt_conv : Conversation = {
    ..test_conversation(),
    session_id: "desktop-wt",
    checkout: worktree_checkout(workspace, "wt"),
  }
  let with_wt = {
    ..test_model().with_dev(dev => {
      dev
      .with_workspaces([workspace])
      .with_worktrees(workspace, [wt_row], generation=1)
    }),
    conversations: [wt_conv],
    active_session: wt_conv.session_id,
  }
  assert_true(terminal_target(with_wt).placement is Some(@interop.Worktree(..)))
  let (_, retired) = update(
    dispatch,
    FromDevice(
      wt_conv.device,
      WorktreesChanged([{ ..wt_row, present: false, }], workspace~),
    ),
    with_wt,
  )
  assert_true(
    terminal_target(retired).placement is Some(@interop.MissingWorktree(..)),
  )
  assert_true(
    commands ==
    [
      @terminal.Command::retire_session(
        channel=wt_conv.device,
        session=wt_conv.session_id,
      ),
      @terminal.Command::sync(),
    ],
  )
  // 4. Visual-only updates (maximize toggle) emit no terminal coordination command.
  commands.clear()
  let (_, maximized) = update(
    dispatch,
    TerminalPanelAction(@terminal.ToggleMaximized),
    opened,
  )
  assert_true(maximized.terminal_panel.maximized)
  assert_true(commands.is_empty())
}

///|
test "standalone no-project drafts disable terminal open until a directory is allocated" {
  let dispatch = test_dispatch()
  let channel = @interop.ChannelId::Local
  let group = channel.test_resource("/host/conversation/workspaces")
  let folder = channel.test_resource("/host/conversation/workspaces/draft-1")
  let draft_conv : Conversation = {
    ..test_conversation(),
    session_id: "draft-1",
    checkout: { store: group, location: Known(Standalone), },
  }
  let unallocated = {
    ..test_model().with_dev(dev => {
      ..dev,
      conversation_workspace: Some(group),
      conversation_directory: Some(("draft-1", Available(None))),
    }),
    conversations: [draft_conv],
    active_session: "draft-1",
  }
  assert_true(
    terminal_target(unallocated).placement is Some(@interop.Scratch(root=None)),
  )
  // Opening the terminal is blocked before a standalone directory exists.
  let (_, still_closed) = update(dispatch, ToggleTerminal, unallocated)
  assert_false(still_closed.terminal_panel.open)
  let closed_actions = unallocated.chat_header_actions(
    unallocated.chat_column(),
  )
  guard closed_actions.iter().find_first(action => action is Terminal(..))
    is Some(Terminal(open=false, enabled=false, workspace=false) as action) else {
    fail("expected disabled terminal action without workspace")
  }
  assert_false(action.available())
  assert_true(action.message() is None)
  assert_eq(
    action.title(SimplifiedChinese),
    "发送消息或选择项目后可打开终端",
  )
  // An already-open panel can still be closed from the header or shortcut.
  let already_open = unallocated.open_terminal_panel()
  let open_actions = already_open.chat_header_actions(
    already_open.chat_column(),
  )
  guard open_actions.iter().find_first(action => action is Terminal(..))
    is Some(Terminal(open=true, enabled=false, workspace=false) as open_action) else {
    fail("expected closeable terminal action while panel is open")
  }
  assert_true(open_action.available())
  assert_true(open_action.message() is Some(ToggleTerminal))
  let (_, hidden) = update(dispatch, ToggleTerminal, already_open)
  assert_false(hidden.terminal_panel.open)
  // Once a turn starts and allocates the standalone directory, the button
  // enables and opens the terminal.
  let (_, checking) = update_dev(
    dispatch,
    SessionCommandDelivered(
      session="draft-1",
      id="set-goal",
      command=@wire.GoalSet(text="build", auto=false),
      delivery=@engine_session.Accepted,
      message=None,
    ),
    unallocated,
  )
  let (_, allocated) = update_dev(
    dispatch,
    ConversationDirectoryLoaded(
      session="draft-1",
      generation=checking.dev().directory_generation,
      Available(Some(folder)),
    ),
    checking,
  )
  assert_true(
    terminal_target(allocated).placement is Some(@interop.Scratch(root=Some(_))),
  )
  let ready_actions = allocated.chat_header_actions(allocated.chat_column())
  guard ready_actions.iter().find_first(action => action is Terminal(..))
    is Some(Terminal(open=false, enabled=true, workspace=true) as ready_action) else {
    fail("expected enabled terminal action once standalone directory exists")
  }
  assert_true(ready_action.available())
  let (_, opened) = update(dispatch, ToggleTerminal, allocated)
  assert_true(opened.terminal_panel.open)
}
