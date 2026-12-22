///|
test "a blank Cloud terminal cannot fall back to the selected local workspace" {
  let dispatch = test_dispatch()
  let (_, blank) = update(
    dispatch,
    CloudAction(@cloud.Create),
    integrated_cloud_model(),
  )
  let ctx = terminal_ctx(blank)
  assert_true(ctx.channel is @pty.Cloud(account="fixture-user", ..))
  assert_true(ctx.placement is None)
  let (_, starting) = update(dispatch, Terminal(@terminal.Msg::toggle()), blank)
  assert_true(starting.cloud.creating_session())
  assert_false(starting.terminal.is_open())
  assert_true(terminal_ctx(starting).placement is None)
}

///|
test "old-account Cloud terminal readiness cannot open a terminal after sign-out" {
  let dispatch = test_dispatch()
  let model = integrated_cloud_model()
  let (_, signed_out) = update(
    dispatch,
    AccountLoaded(model.account_epoch, Ok(None)),
    model,
  )
  let (_, ignored) = update(
    dispatch,
    CloudAction(@cloud.TerminalReady(model.cloud.epoch, "cloud-a", None)),
    signed_out,
  )
  assert_true(ignored.terminal == signed_out.terminal)
}

///|
test "Cloud hides the terminal button when allow_shell is false and shows it on drafts while pending" {
  let dispatch = test_dispatch()
  let has_terminal = (model : Model) => {
    model
    .chat_header_actions(model.chat_column())
    .any(action => action is Terminal(..))
  }
  let base = integrated_cloud_model()
  assert_eq(base.cloud.allow_shell, None)
  assert_true(has_terminal(base))
  let (_, draft) = update(dispatch, CloudAction(@cloud.Create), base)
  assert_true(draft.cloud_draft_identity() is Some(_))
  assert_eq(draft.cloud.allow_shell, None)
  assert_true(has_terminal(draft))
  let (_, refreshed) = update(dispatch, CloudAction(@cloud.Refresh), draft)
  let (_, disallowed) = update(
    dispatch,
    CloudAction(
      @cloud.Listed(
        refreshed.cloud.epoch,
        refreshed.cloud.list_request,
        refreshed.cloud.sessions,
        projects=[],
        allow_shell=Some(false),
        etag=None,
        at_ms=100.0,
      ),
    ),
    refreshed,
  )
  assert_eq(disallowed.cloud.allow_shell, Some(false))
  assert_false(has_terminal(disallowed))
  let (_, saved_disallowed) = update(
    dispatch,
    OpenCloudConversation(account="fixture-user", session="cloud-a"),
    disallowed,
  )
  assert_false(has_terminal(saved_disallowed))
  assert_true(
    saved_disallowed
    .chat_header_actions(saved_disallowed.chat_column())
    .contains(CloudExport),
  )
  let saved_allowed = {
    ..saved_disallowed,
    cloud: { ..saved_disallowed.cloud, allow_shell: Some(true), },
  }
  assert_true(has_terminal(saved_allowed))
}

///|
test "Cloud TerminalReady opens the terminal only while the created session stays in foreground" {
  let dispatch : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let base = integrated_cloud_model()
  // Draft left before creation completes allocates no hidden terminal tab.
  let (_, draft) = update(dispatch, CloudAction(@cloud.Create), base)
  let (_, starting) = update(dispatch, Terminal(@terminal.Msg::toggle()), draft)
  let req = starting.cloud.creation.unwrap().request
  let (_, left) = update(
    dispatch,
    OpenCloudConversation(account="fixture-user", session="cloud-a"),
    starting,
  )
  let (_, created_bg) = update(
    dispatch,
    CloudAction(@cloud.Created(left.cloud.epoch, req, "cloud-bg")),
    left,
  )
  let (_, ready_bg) = update(
    dispatch,
    CloudAction(@cloud.TerminalReady(created_bg.cloud.epoch, "cloud-bg", None)),
    created_bg,
  )
  assert_false(ready_bg.terminal.is_open())
  assert_true(ready_bg.terminal == created_bg.terminal)
  // Staying on the draft opens the panel when creation finishes.
  let (_, created_fg) = update(
    dispatch,
    CloudAction(@cloud.Created(starting.cloud.epoch, req, "cloud-fg")),
    starting,
  )
  let (_, ready_fg) = update(
    dispatch,
    CloudAction(@cloud.TerminalReady(created_fg.cloud.epoch, "cloud-fg", None)),
    created_fg,
  )
  assert_true(ready_fg.terminal.is_open())
}
