// Shell half of unified Quick Open. The `quick_open` package owns its query,
// rows, modal lifecycle, and Host search cache; this file owns only the
// controlled open request, which conversation scope may open it, the reactive
// `Props` projection in the view graph, and where an accepted row lands.

///|
fn Model::quick_open_open(self : Model) -> Bool {
  self.quick_open is Some(_)
}

///|
/// Conversation and checkout scope searched by Quick Open. Derived solely from
/// route, account, and checkout placement without reading editor tabs or the
/// file-editor state.
fn Model::quick_open_scope(self : Model) -> @quick_open.Scope? {
  if self.cloud_selected() {
    guard self.cloud_identity()
      is Some(@interop.Cloud(account~, session~) as owner) &&
      self.cloud.user_id == Some(account) &&
      self.account is Some(credentials) &&
      credentials.user.user_id == account &&
      @resource.cloud_root(@cloud_client.cloud_origin, account, session)
      is Some(root) else {
      return None
    }
    return Some(
      @quick_open.Scope::cloud(owner~, root~, access={
        token: credentials.token,
        epoch: self.cloud.epoch,
      }),
    )
  }
  guard self.active_checkout() is Some(active) else { return None }
  Some(
    @quick_open.Scope::host(
      owner=active.owner,
      root?=active.placement.bind(placement => placement.checkout_root()),
    ),
  )
}

///|
/// The palette scope when the shortcut may open it. Another modal or a lost
/// bridge already owns the screen, and the palette would render over it with
/// no way back; a device-less Cloud session has no bridge to lose. Callers
/// still ask the scope whether it `supports` the requested provider.
fn Model::quick_open_target(self : Model) -> @quick_open.Scope? {
  guard self.project_picker is None &&
    self.cloud_project_editor is None &&
    self.archive_confirm is None &&
    !(self.delete_confirm is Open(_)) &&
    !self.keyboard_shortcuts_open &&
    !self.downloads_open &&
    !self.adding_device &&
    !self.self_update.confirming_restart() &&
    (self.cloud_selected() || !(self.bridge_state() is BridgeLost(_))) else {
    return None
  }
  self.quick_open_scope()
}

///|
/// Answer the shortcut by updating the controlled open request.
fn open_quick_open(
  model : Model,
  provider : @quick_open.Provider,
) -> (@cmd.Cmd, Model) {
  guard model.quick_open_target() is Some(scope) && scope.supports(provider) else {
    return (@cmd.none, model)
  }
  let seq = model.quick_open_seq + 1
  (
    @cmd.none,
    {
      ..model,
      quick_open: Some({
        owner: scope.owner,
        cloud_access: scope.cloud_access,
        request: { provider, seq, },
      }),
      quick_open_seq: seq,
    },
  )
}

///|
/// Close the controlled open request when the user dismisses the active run.
/// Stale dismissals from an earlier `seq` are ignored.
fn dismiss_quick_open(model : Model, seq~ : Int32) -> (@cmd.Cmd, Model) {
  guard model.quick_open is Some(session) && session.request.seq == seq else {
    return (@cmd.none, model)
  }
  (@cmd.none, { ..model, quick_open: None, })
}

///|
/// Coordinate the independent `@quick_open.component` in the same microtask
/// drain whenever the controlled open request or its active scope changes
/// (zero animation-frame lag, close-before-show ordering for competing
/// dialogs like `ProjectPicker`).
fn reconcile_quick_open_lifecycle(
  dispatch : @cmd.Emit[Msg],
  previous : Model,
  model : Model,
) -> @cmd.Cmd {
  let was_open = previous.quick_open is Some(_)
  let is_open = model.quick_open is Some(_)
  if previous.quick_open != model.quick_open ||
    (
      (was_open || is_open) &&
      previous.quick_open_scope() != model.quick_open_scope()
    ) {
    dispatch(QuickOpenSync)
  } else {
    @cmd.none
  }
}

///|
/// Open an accepted Quick Open target in the same root transition that retires
/// the controlled modal request. Stale accepts from a superseded `seq`,
/// conversation, or checkout `root` are ignored.
fn accept_quick_open(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  seq~ : Int32,
  root~ : @common.Uri?,
  target~ : @quick_open.Accepted,
) -> (@cmd.Cmd, Model) {
  guard model.quick_open is Some(session) && session.request.seq == seq else {
    return (@cmd.none, model)
  }
  let model = { ..model, quick_open: None, }
  guard model.quick_open_scope() is Some(scope) &&
    scope.owner == session.owner &&
    scope.cloud_access == session.cloud_access &&
    scope.root == root else {
    return (@cmd.none, model)
  }
  if model.cloud_selected() {
    // An accepted row names an exact indexed path. Open it literally, as the
    // Cloud file tree does, rather than parsing it as a Markdown file link.
    guard scope.root is Some(root) else { return (@cmd.none, model) }
    return open_cloud_relative(
      dispatch,
      model,
      root,
      Relative(target.path),
      target.range,
    )
  }
  request_open_workspace_path(
    dispatch,
    { ..model, screen: Chat, },
    target.path,
    target.range,
  )
}

///|
test "controlled Quick Open sequences and checkout root fence stale dismissals and accepts" {
  let dispatch = test_dispatch()
  let base = test_model()
  let (_, first) = update(dispatch, QuickOpenOpen(@quick_open.Files), base)
  assert_true(first.quick_open_open())
  guard first.quick_open is Some(first_session) else {
    fail("expected open Quick Open session")
  }
  assert_eq(first_session.request.seq, 1)
  // Switching provider bumps seq while keeping the modal open.
  let (_, second) = update(dispatch, QuickOpenOpen(@quick_open.Symbols), first)
  guard second.quick_open is Some(second_session) else {
    fail("expected open Quick Open session after provider switch")
  }
  assert_eq(second_session.request.seq, 2)
  assert_true(second_session.request.provider is @quick_open.Symbols)
  // Stale dismiss or accept from seq 1 must not close or navigate seq 2.
  let (_, after_stale_dismiss) = update(
    dispatch,
    QuickOpenDismissed(seq=1),
    second,
  )
  assert_true(after_stale_dismiss.quick_open_open())
  let current_root = second.quick_open_scope().bind(scope => scope.root)
  let (_, after_stale_accept) = update(
    dispatch,
    QuickOpenAccepted(seq=1, root=current_root, target={
      path: "src/main.mbt",
      range: None,
    }),
    second,
  )
  assert_true(after_stale_accept.quick_open_open())
  // Accept carrying a superseded checkout root closes the modal without opening.
  let (_, after_wrong_root) = update(
    dispatch,
    QuickOpenAccepted(seq=2, root=None, target={
      path: "src/main.mbt",
      range: None,
    }),
    second,
  )
  assert_false(after_wrong_root.quick_open_open())
  assert_true(after_wrong_root.active_workspace_file() is None)
  // Current seq dismiss closes the modal cleanly.
  let (_, dismissed) = update(dispatch, QuickOpenDismissed(seq=2), second)
  assert_false(dismissed.quick_open_open())
}
