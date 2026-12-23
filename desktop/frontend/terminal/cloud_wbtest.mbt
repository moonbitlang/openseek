///|
fn cloud_target(session : String) -> Target {
  Target::cloud(account="account", session~, ready=true, epoch=1)
}

///|
test "Cloud terminal groups and exit events are scoped by connection, not PTY id" {
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let callbacks = noop_callbacks()
  let a = cloud_target("a")
  let b = cloud_target("b")
  let (_, state) = open_new_tab(State::empty(), a)
  let key_a = state.tabs[0].key
  let (_, state) = update(
    emit,
    callbacks,
    EmulatorReady(key=key_a, cols=80, rows=24),
    state,
    open_sync(a),
  )
  let (_, state) = update(
    emit,
    callbacks,
    Opened(key=key_a, session=test_session(a.channel, "pty-1")),
    state,
    open_sync(a),
  )
  let (_, state) = open_new_tab(state, b)
  let key_b = state.tabs[1].key
  let (_, state) = update(
    emit,
    callbacks,
    EmulatorReady(key=key_b, cols=80, rows=24),
    state,
    open_sync(b),
  )
  let (_, state) = update(
    emit,
    callbacks,
    Opened(key=key_b, session=test_session(b.channel, "pty-1")),
    state,
    open_sync(b),
  )
  assert_eq(state.visible_tabs(a).length(), 1)
  assert_eq(state.visible_tabs(b).length(), 1)
  let (_, state) = update(
    emit,
    callbacks,
    SessionExited(channel=a.channel, transport=None, id="pty-1", code=0),
    state,
    open_sync(b),
  )
  assert_eq(state.visible_tabs(a).length(), 0)
  assert_eq(state.visible_tabs(b).length(), 1)
  assert_true(state.tabs[0].key == key_b)
}

///|
test "Cloud disconnect never respawns a terminal until an explicit new terminal" {
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let callbacks = noop_callbacks()
  let ctx = cloud_target("a")
  let (state, _) = sync(emit, State::empty(), open_sync(ctx))
  assert_eq(state.tabs.length(), 1)
  let (_, state) = update(
    emit,
    callbacks,
    CloudDisconnected(connection=ctx.channel, authenticated=true, reason=None),
    state,
    open_sync(ctx),
  )
  let (state, _) = sync(emit, state, open_sync(ctx))
  assert_true(state.tabs.is_empty())
  assert_true(state.interrupted_channels.contains(ctx.channel))
  let (hidden, _) = sync(emit, state, closed_sync(ctx, op_seq=2))
  let (reopened, _) = sync(emit, hidden, open_sync(ctx, op_seq=3))
  assert_true(reopened.tabs.is_empty())
  assert_true(reopened.interrupted_channels.contains(ctx.channel))
  let (_, state) = update(
    emit,
    callbacks,
    NewTerminal,
    reopened,
    open_sync(ctx, op_seq=3),
  )
  assert_eq(state.tabs.length(), 1)
  assert_false(state.interrupted_channels.contains(ctx.channel))
}

///|
test "failed Cloud authentication restores an unstarted bang command and account retirement clears failures" {
  let messages : Array[Msg] = []
  let emit : @cmd.Emit[Msg] = @cmd.Emit(msg => {
    messages.push(msg)
    @cmd.none
  })
  let callbacks = noop_callbacks()
  let ctx = cloud_target("a")
  let (_, state) = open_new_tab(State::empty(), ctx, command={
    shell: "submission",
    text: "echo hi",
  })
  let (_, state) = update(
    emit,
    callbacks,
    CloudDisconnected(
      connection=ctx.channel,
      authenticated=false,
      reason=Some("Shell access is not enabled for this account"),
    ),
    state,
    open_sync(ctx),
  )
  assert_true(state.tabs.is_empty())
  assert_true(
    messages
    is [
      Notify(
        CommandNotStarted(
          shell="submission",
          message="Shell access is not enabled for this account",
        ),
      ),
    ],
  )
  assert_true(
    state.cloud_failures
    is [(_, Some("Shell access is not enabled for this account"))],
  )
  let (_, retried) = update(emit, callbacks, NewTerminal, state, open_sync(ctx))
  assert_true(retried.cloud_failures.is_empty())
  let (_, retired) = update(
    emit,
    callbacks,
    External(Command::disconnect_cloud_account(account="account", epoch=1)),
    state,
    open_sync(ctx),
  )
  assert_true(retired.cloud_failures.is_empty())
  assert_true(retired.interrupted_channels.is_empty())
}

///|
test "repeated emulator readiness opens only one PTY while authentication is pending" {
  let ctx = cloud_target("session")
  let emit = @cmd.Emit(_ => @cmd.none)
  let callbacks = noop_callbacks()
  let (_, state) = update(
    emit,
    callbacks,
    NewTerminal,
    State::empty(),
    open_sync(ctx),
  )
  let tab = state.tabs[0]
  let (_, opening) = update(
    emit,
    callbacks,
    EmulatorReady(key=tab.key, cols=80, rows=24),
    state,
    open_sync(ctx),
  )
  assert_true(
    opening.tabs[0].phase is Opening(sent_size={ cols: 80, rows: 24, }),
  )
  let (_, repeated) = update(
    emit,
    callbacks,
    EmulatorReady(key=tab.key, cols=80, rows=24),
    opening,
    open_sync(ctx),
  )
  assert_true(repeated.tabs == opening.tabs)
  assert_false(
    repeated.tabs[0].awaits_session(
      checkout_ready=true,
      active_group=workspace_key(ctx),
    ),
  )
}
