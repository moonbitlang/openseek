///|
test "Cloud workspace invalidation fences authentication and keeps hidden documents lazy" {
  let ctx = cloud_ctx("account", "session", 4)
  let visible = ctx.resource(Relative("visible.txt")).unwrap()
  let background = ctx.resource(Relative("background.txt")).unwrap()
  let ctx = {
    ..ctx,
    active_file: Some(visible),
    open_files: [visible, background],
  }
  let (base, _) = sync(test_emit(), State::empty(), ctx)
  let base = {
    ..base,
    docs: Map([
      (visible, loaded_doc("visible.txt")),
      (background, loaded_doc("background.txt")),
    ]),
    explorer_mode: ExplorerSearch,
  }
  for
    event in [
      WorkspaceInvalidated(owner=ctx.owner, auth_epoch=3),
      WorkspaceInvalidated(
        owner=@interop.Cloud(account="other", session="session"),
        auth_epoch=4,
      ),
    ] {
    let (_, ignored) = update(test_emit(), event, base, ctx)
    assert_true(ignored == base)
  }
  let event = WorkspaceInvalidated(owner=ctx.owner, auth_epoch=4)
  let (_, invalidated) = update(test_emit(), event, base, ctx)
  assert_eq(invalidated.request_epoch, base.request_epoch + 1)
  assert_true(
    invalidated.docs.get(background)
    is Some({ state: TabLoaded(..), stale: true, .. }),
  )
  assert_true(invalidated.explorer_mode is ExplorerSearch)
  let (_, again) = update(test_emit(), event, invalidated, ctx)
  assert_eq(again.request_epoch, invalidated.request_epoch + 1)
  let (_, hidden) = update(test_emit(), event, base, {
    ..ctx,
    panel_open: false,
  })
  assert_true(hidden.loading.is_empty())
  assert_true(
    hidden.docs.get(visible) is Some({ state: TabLoaded(..), stale: true, .. }),
  )
}

///|
test "Cloud reconciles only the parent of a structural event from the current selection" {
  let ctx = cloud_ctx("account", "session", 4)
  let file = ctx.resource(Relative("left/open.mbt")).unwrap()
  let ctx = { ..ctx, open_files: [file], active_file: Some(file), }
  let (initial, _) = sync(test_emit(), State::empty(), ctx)
  let left = @pathx.Relative("left")
  let right = @pathx.Relative("right")
  let state = {
    ..initial,
    docs: Map([(file, loaded_doc("open.mbt"))]),
    children: Map([(@pathx.Relative::root(), []), (left, []), (right, [])]),
    expanded: [left, right],
    loading: [],
  }
  let selection = state.watch_selection(ctx).unwrap()
  assert_eq(selection.files, [Relative("left/open.mbt")])
  assert_eq(selection.directories, [@pathx.Relative::root(), left, right])
  let generation = cloud_watch_id(
    ctx,
    ctx.cloud_files.unwrap(),
    selection.body(),
  )
  let root = ctx.root().unwrap()
  let event = FsChanged(
    root~,
    generation~,
    changes=Some([Created(Relative("right/new.txt"))]),
  )
  let (_, next) = update(test_emit(), event, state, ctx)
  assert_eq(next.loading, [right])
  assert_eq(next.request_epoch, state.request_epoch)
  assert_true(next.docs == state.docs)
  let (_, quiet) = update(
    test_emit(),
    FsChanged(
      root~,
      generation~,
      changes=Some([Modified(Relative("right/notes.txt"))]),
    ),
    state,
    ctx,
  )
  assert_true(quiet == state)
  let (_, retired) = update(test_emit(), event, state, {
    ..ctx,
    cloud_files: Some({ model_host: None, epoch: 5, token: "new", }),
  })
  assert_true(retired == state)
  assert_true(
    state.watch_selection({ ..ctx, panel_open: false, open_files: [], }) is None,
  )
}
