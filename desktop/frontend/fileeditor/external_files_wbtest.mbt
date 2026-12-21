///|
test "external documents share the document lifecycle without workspace membership" {
  let file = test_ctx().test_resource("/outside/notes.md")
  let ctx = { ..test_ctx(), open_files: [file], active_file: Some(file), }
  let before = owned_state()
  let emit = test_emit()
  let (_, opened) = open_file(
    emit,
    before,
    ctx,
    file,
    range=None,
    had_active=false,
  )
  let (_, repeated) = open_file(
    emit,
    before,
    ctx,
    file,
    range=None,
    had_active=false,
  )
  assert_true(opened == repeated)
  assert_true(before.docs.is_empty())
  assert_true(
    opened.docs.get(file) is Some({ state: TabLoading, review: None, .. }),
  )
  assert_true(ctx.relative(file) is None)
  assert_true(opened.error is None)
  assert_true(opened.watched_paths(ctx) is Some({ files: [], .. }))
  let loaded = FileLoaded(
    owner=ctx.owner,
    epoch=ctx.request_epoch,
    path=file,
    name="notes.md",
    file=Content(content="outside", sig="1:0"),
    file_link_generation=None,
    review_generation=None,
    range=None,
    annotation=None,
  )
  let (_, ready) = update(emit, loaded, opened, ctx)
  let (_, again) = update(emit, loaded, opened, ctx)
  assert_true(ready == again)
  assert_true(
    ready.docs.get(file)
    is Some({ state: TabLoaded(content="outside", ..), review: None, .. }),
  )
  // The external poll uses the same signatures and stale-document handling.
  let background = { ..ctx, active_file: None, }
  let changed = StatsLoaded(
    recheck_diagnostics=false,
    owner=ctx.owner,
    epoch=ctx.request_epoch,
    stats=[{ path: file, signature: Present("2:0"), }],
  )
  let (_, stale) = update(emit, changed, ready, background)
  let (_, same_stale) = update(emit, changed, ready, background)
  assert_true(stale == same_stale)
  assert_true(stale.docs.get(file) is Some({ stale: true, .. }))
  let (_, polled) = update(emit, RefreshExternalFiles, stale, background)
  assert_true(polled == stale)
  let (_, closed) = close_document(
    emit,
    stale,
    ctx,
    file,
    next=None,
    was_active=true,
  )
  assert_true(closed.docs.is_empty())
}

///|
test "absolute document keys distinguish devices and equal basenames" {
  let local_file = test_ctx().test_resource("/outside/notes.md")
  let other = test_ctx().test_resource("/another/notes.md")
  guard @resource.of_path(
      @interop.ChannelId::Remote("other"),
      "/outside/notes.md",
    )
    is Some(remote) else {
    fail("expected an absolute remote resource")
  }
  let docs : Map[@common.Uri, Doc] = Map([])
  docs[local_file] = loaded_doc("local.md")
  docs[other] = loaded_doc("other.md")
  docs[remote] = loaded_doc("remote.md")
  assert_eq(docs.length(), 3)
  assert_true(docs.get(local_file) is Some({ name: "local.md", .. }))
  assert_true(docs.get(remote) is Some({ name: "remote.md", .. }))
}

///|
test "external poll and workspace fs.changed keep active reloads and diagnostics scopes distinct" {
  let emit = test_emit()
  let external = test_ctx().test_resource("/outside/notes.mbt")
  let workspace_file = test_file("src/main.mbt")
  let docs : Map[@common.Uri, Doc] = Map([])
  docs[external] = {
    name: "notes.mbt",
    state: TabLoaded(content="outside v1", sig="1:0"),
    review: None,
    stale: false,
  }
  docs[workspace_file] = {
    name: "main.mbt",
    state: TabLoaded(content="ws v1", sig="1:0"),
    review: None,
    stale: false,
  }
  let external_ctx = {
    ..test_ctx(),
    open_files: [external, workspace_file],
    active_file: Some(external),
  }
  let (synced, _) = sync(emit, { ..owned_state(), docs, }, external_ctx)
  assert_true(synced.polled_files(external_ctx) == [external])
  guard synced.watched_paths(external_ctx) is Some(watched) else {
    fail("expected workspace watcher for open workspace file")
  }
  assert_true(watched.files == [@pathx.Relative("src/main.mbt")])
  // External poll dispatches stats with `recheck_diagnostics=false`; an active
  // external file whose signature changed reloads eagerly without marking stale.
  let (_, polled) = update(emit, RefreshExternalFiles, synced, external_ctx)
  assert_true(polled == synced)
  let external_stats = StatsLoaded(
    recheck_diagnostics=false,
    owner=external_ctx.owner,
    epoch=external_ctx.request_epoch,
    stats=[{ path: external, signature: Present("2:0"), }],
  )
  let (_, reloading_external) = update(
    emit, external_stats, polled, external_ctx,
  )
  let (_, reloading_again) = update(emit, external_stats, polled, external_ctx)
  assert_true(reloading_external == reloading_again)
  assert_true(
    reloading_external.docs.get(external)
    is Some(
      { state: TabLoaded(content="outside v1", sig="1:0"), stale: false, .. },
    ),
  )
  assert_true(
    reloading_external.docs.get(workspace_file)
    is Some({ state: TabLoaded(content="ws v1", sig="1:0"), stale: false, .. }),
  )
  let (_, updated_external) = update(
    emit,
    FileLoaded(
      owner=external_ctx.owner,
      epoch=external_ctx.request_epoch,
      path=external,
      name="notes.mbt",
      file=Content(content="outside v2", sig="2:0"),
      file_link_generation=None,
      review_generation=None,
      range=None,
      annotation=None,
    ),
    reloading_external,
    external_ctx,
  )
  assert_true(
    updated_external.docs.get(external)
    is Some(
      { state: TabLoaded(content="outside v2", sig="2:0"), stale: false, .. },
    ),
  )
  // Workspace `fs.changed` for a MoonBit file drives `recheck_diagnostics=true`
  // on the workspace path without touching external files.
  let ws_ctx = { ..external_ctx, active_file: Some(workspace_file), }
  assert_true(Modified(Relative("src/main.mbt")).moonbit_relevant())
  assert_false(Modified(Relative("README.md")).moonbit_relevant())
  let ws_changed = FsChanged(
    root=ws_ctx.test_root(),
    generation=ws_ctx.watch_identity(updated_external.watch_generation),
    changes=Some([Modified(Relative("src/main.mbt"))]),
  )
  let (_, after_fs_changed) = update(emit, ws_changed, updated_external, ws_ctx)
  let (_, after_fs_changed_again) = update(
    emit, ws_changed, updated_external, ws_ctx,
  )
  assert_true(after_fs_changed == after_fs_changed_again)
  let ws_stats = StatsLoaded(
    recheck_diagnostics=true,
    owner=ws_ctx.owner,
    epoch=ws_ctx.request_epoch,
    stats=[{ path: workspace_file, signature: Present("2:0"), }],
  )
  let (_, reloading_ws) = update(emit, ws_stats, after_fs_changed, ws_ctx)
  assert_true(
    reloading_ws.docs.get(workspace_file)
    is Some({ state: TabLoaded(content="ws v1", sig="1:0"), stale: false, .. }),
  )
  let (_, updated_ws) = update(
    emit,
    FileLoaded(
      owner=ws_ctx.owner,
      epoch=ws_ctx.request_epoch,
      path=workspace_file,
      name="main.mbt",
      file=Content(content="ws v2", sig="2:0"),
      file_link_generation=None,
      review_generation=None,
      range=None,
      annotation=None,
    ),
    reloading_ws,
    ws_ctx,
  )
  assert_true(
    updated_ws.docs.get(workspace_file)
    is Some({ state: TabLoaded(content="ws v2", sig="2:0"), stale: false, .. }),
  )
  assert_true(
    active_moonbit_diagnostics(
      emit,
      ws_ctx.owner,
      updated_ws.request_epoch,
      ws_ctx.root(),
      updated_ws.docs,
      ws_ctx.active_file,
    )
    is Some(_),
  )
  let failed_watch = {
    ..updated_ws,
    watch_error: Some(Diagnostic("watcher disconnected")),
  }
  assert_true(failed_watch.polled_files(ws_ctx) == [external, workspace_file])
}
