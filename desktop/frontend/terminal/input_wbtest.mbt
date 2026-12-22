///|
fn input_fixture() -> (Ctx, State) raise {
  guard @resource.of_path(@interop.ChannelId::Local, "/work/input")
    is Some(root) else {
    fail("invalid fixture")
  }
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let ctx = local_ctx("input", @interop.WorkspaceRoot(root~))
  let (_, state) = update(emit, ToggleTerminal, State::empty(), ctx)
  let key = state.tabs[0].key
  let (_, state) = update(
    emit,
    EmulatorReady(key~, cols=80, rows=24),
    state,
    ctx,
  )
  (ctx, state)
}

///|
test "InputPaused fences stale session ids, preserves first pause reason, and surfaces InputFailed once" {
  let messages : Array[Msg] = []
  let emit : @cmd.Emit[Msg] = @cmd.Emit(msg => {
    messages.push(msg)
    @cmd.none
  })
  let (ctx, opening) = input_fixture()
  let key = opening.tabs[0].key
  let running = update(
      emit,
      Opened(key~, session=test_session(Host(@interop.ChannelId::Local), "pty")),
      opening,
      ctx,
    ).1
  // Mismatched session id or pre-open None on a Running tab is ignored.
  assert_true(
    update(
      emit,
      InputPaused(
        key~,
        session_id=Some("other-pty"),
        failure=WriteFailed("stale"),
      ),
      running,
      ctx,
    ).1 ==
    running,
  )
  assert_true(
    update(
      emit,
      InputPaused(key~, session_id=None, failure=BufferLimitExceeded),
      running,
      ctx,
    ).1 ==
    running,
  )
  // Matching write failure pauses the tab and emits one InputFailed event.
  let paused = update(
      emit,
      InputPaused(
        key~,
        session_id=Some("pty"),
        failure=WriteFailed("PTY write failed"),
      ),
      running,
      ctx,
    ).1
  assert_true(paused.tabs[0].phase is Running(_))
  assert_true(paused.tabs[0].input_pause is Some(Failed(_)))
  assert_eq(messages.length(), 1)
  assert_true(messages[0] is Notify(InputFailed(..)))
  // A late ConnectionLost must not overwrite the first pause reason or double-emit.
  let after_late_loss = update(
      emit,
      InputPaused(key~, session_id=Some("pty"), failure=ConnectionLost),
      paused,
      ctx,
    ).1
  assert_true(after_late_loss == paused)
  assert_eq(messages.length(), 1)
}

///|
test "connection loss recovers cleanly in either callback order and InputAccepted clears the banner" {
  let remote : @interop.ChannelId = Remote("device")
  guard @resource.of_path(remote, "/work/input") is Some(root) else {
    fail("invalid fixture")
  }
  let ctx : Ctx = {
    host_name: None,
    connection_notice: None,
    channel: Host(remote),
    session: "input",
    placement: Some(@interop.WorkspaceRoot(root~)),
    dark_mode: false,
    connected: true,
  }
  for reply_first in [true, false] {
    let messages : Array[Msg] = []
    let emit : @cmd.Emit[Msg] = @cmd.Emit(msg => {
      messages.push(msg)
      @cmd.none
    })
    let (_, opening) = update(emit, ToggleTerminal, State::empty(), ctx)
    let key = opening.tabs[0].key
    let (_, opening) = update(
      emit,
      EmulatorReady(key~, cols=80, rows=24),
      opening,
      ctx,
    )
    let mut state = update(
        emit,
        Opened(key~, session=test_session(Host(remote), "old")),
        opening,
        ctx,
      ).1
    state = { ..state, live_channels: [Host(remote)], }
    let failure = InputPaused(
      key~,
      session_id=Some("old"),
      failure=ConnectionLost,
    )
    if reply_first {
      state = update(emit, failure, state, ctx).1
      assert_true(state.tabs[0].input_pause is Some(Reconnecting))
    }
    let down = { ..ctx, connected: false, }
    state = state.reconcile(
        emit,
        Input(ctx=down, live_channels=[], has_devices=true),
      ).0
    assert_true(state.open)
    assert_true(state.tabs.is_empty())
    assert_true(state.interrupted_channels.contains(Host(remote)))
    if !reply_first {
      assert_true(update(emit, failure, state, down).1 == state)
    }
    state = state.reconcile(
        emit,
        Input(ctx~, live_channels=[remote], has_devices=true),
      ).0
    assert_eq(state.tabs.length(), 1)
    let replacement_key = state.tabs[0].key
    assert_true(replacement_key != key)
    state = update(
        emit,
        EmulatorReady(key=replacement_key, cols=80, rows=24),
        state,
        ctx,
      ).1
    state = update(
        emit,
        Opened(key=replacement_key, session=test_session(Host(remote), "new")),
        state,
        ctx,
      ).1
    assert_true(state.tabs[0].input_pause is None)
    assert_true(update(emit, failure, state, ctx).1 == state)
    state = update(emit, InputAccepted(connection=Host(remote)), state, ctx).1
    assert_false(state.interrupted_channels.contains(Host(remote)))
    assert_false(messages.any(msg => msg is Notify(InputFailed(..))))
  }
}

///|
test "OpenFailed on a shell tab clears pre-open input pause state" {
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let (ctx, opening) = input_fixture()
  let key = opening.tabs[0].key
  let (_, overflowed) = update(
    emit,
    InputPaused(key~, session_id=None, failure=BufferLimitExceeded),
    opening,
    ctx,
  )
  assert_true(overflowed.tabs[0].input_pause is Some(Failed(_)))
  let (_, failed) = update(
    emit,
    OpenFailed(key~, message="open refused", uncertain=false),
    overflowed,
    ctx,
  )
  assert_true(failed.tabs[0].phase is Failed(message="open refused"))
  assert_true(failed.tabs[0].input_pause is None)
}
