///|
fn tree_reveal_entry(name : String, path : String, is_dir~ : Bool) -> FileEntry {
  { name, path: @pathx.Relative(path), is_dir, }
}

///|
test "switching active_file expands collapsed ancestors and settles reveal" {
  let emit = test_emit()
  let root = @pathx.Relative::root()
  let src = @pathx.Relative("src")
  let lib = @pathx.Relative("src/lib")
  let util = @pathx.Relative("src/lib/util.mbt")
  let docs = @pathx.Relative("docs")
  let guide = @pathx.Relative("docs/guide.md")
  let children : Map[@pathx.Relative, Array[FileEntry]] = Map([
    (
      root,
      [
        tree_reveal_entry("src", "src", is_dir=true),
        tree_reveal_entry("docs", "docs", is_dir=true),
      ],
    ),
    (src, [tree_reveal_entry("lib", "src/lib", is_dir=true)]),
    (lib, [tree_reveal_entry("util.mbt", "src/lib/util.mbt", is_dir=false)]),
    (docs, [tree_reveal_entry("guide.md", "docs/guide.md", is_dir=false)]),
  ])
  let initial = { ..owned_state(), children, expanded: [], }
  let util_ctx = {
    ..test_ctx(),
    open_files: [test_file("src/lib/util.mbt"), test_file("docs/guide.md")],
    active_file: Some(test_file("src/lib/util.mbt")),
  }
  let (first, _) = initial.sync_tree_reveal(emit, util_ctx)
  let (first_again, _) = initial.sync_tree_reveal(emit, util_ctx)
  assert_true(first == first_again)
  assert_true(first.expanded == [src, lib])
  assert_eq(first.tree_focus, Some(util))
  assert_true(first.tree_reveal == TreeRevealSettled(util))
  // Switching active_file to another nested file expands its collapsed ancestor
  // without collapsing already-open folders.
  let guide_ctx = { ..util_ctx, active_file: Some(test_file("docs/guide.md")), }
  let (second, _) = first.sync_tree_reveal(emit, guide_ctx)
  assert_true(second.expanded == [src, lib, docs])
  assert_eq(second.tree_focus, Some(guide))
  assert_true(second.tree_reveal == TreeRevealSettled(guide))
}

///|
test "settled active reveal is not re-expanded after manual collapse" {
  let emit = test_emit()
  let root = @pathx.Relative::root()
  let src = @pathx.Relative("src")
  let lib = @pathx.Relative("src/lib")
  let util = @pathx.Relative("src/lib/util.mbt")
  let children : Map[@pathx.Relative, Array[FileEntry]] = Map([
    (root, [tree_reveal_entry("src", "src", is_dir=true)]),
    (src, [tree_reveal_entry("lib", "src/lib", is_dir=true)]),
    (lib, [tree_reveal_entry("util.mbt", "src/lib/util.mbt", is_dir=false)]),
  ])
  let ctx = {
    ..test_ctx(),
    open_files: [test_file("src/lib/util.mbt")],
    active_file: Some(test_file("src/lib/util.mbt")),
  }
  // Quick Open activates the file and reconciles the panel, settling reveal.
  let (revealed, _) = sync(emit, { ..owned_state(), children, }, ctx)
  assert_true(revealed.expanded.contains(src))
  assert_true(revealed.expanded.contains(lib))
  assert_true(revealed.tree_reveal == TreeRevealSettled(util))
  // Manually collapsing an ancestor keeps `TreeRevealSettled`, so later syncs
  // for the same active editor do not re-expand it.
  let (_, collapsed) = update(emit, DirToggle(src), revealed, ctx)
  assert_false(collapsed.expanded.contains(src))
  assert_true(collapsed.tree_reveal == TreeRevealSettled(util))
  let (resynced, _) = collapsed.sync_tree_reveal(emit, ctx)
  assert_false(resynced.expanded.contains(src))
  assert_true(resynced.tree_reveal == TreeRevealSettled(util))
  // Collapsing while a lazy reveal is still pending also settles it so the
  // eventual directory reply cannot re-expand the collapsed ancestor.
  let lazy_children : Map[@pathx.Relative, Array[FileEntry]] = Map([
    (root, [tree_reveal_entry("src", "src", is_dir=true)]),
  ])
  let (pending, _) = { ..owned_state(), children: lazy_children, }.sync_tree_reveal(
    emit, ctx,
  )
  assert_true(pending.tree_reveal == TreeRevealPending(util))
  assert_true(pending.loading == [src])
  let (_, collapsed_pending) = update(emit, DirToggle(src), pending, ctx)
  assert_false(collapsed_pending.expanded.contains(src))
  assert_true(collapsed_pending.tree_reveal == TreeRevealSettled(util))
  let (_, after_load) = update(
    emit,
    DirLoaded(owner=ctx.owner, epoch=ctx.request_epoch, path=src, entries=[
      tree_reveal_entry("lib", "src/lib", is_dir=true),
    ]),
    collapsed_pending,
    ctx,
  )
  let (still_collapsed, _) = after_load.sync_tree_reveal(emit, ctx)
  assert_false(still_collapsed.expanded.contains(src))
  assert_true(still_collapsed.tree_reveal == TreeRevealSettled(util))
}

///|
test "late DirLoaded after switching editors cannot reveal the old editor" {
  let emit = test_emit()
  let root = @pathx.Relative::root()
  let dir_a = @pathx.Relative("a")
  let dir_b = @pathx.Relative("b")
  let old_target = @pathx.Relative("a/old.mbt")
  let new_target = @pathx.Relative("b/new.mbt")
  let children : Map[@pathx.Relative, Array[FileEntry]] = Map([
    (
      root,
      [
        tree_reveal_entry("a", "a", is_dir=true),
        tree_reveal_entry("b", "b", is_dir=true),
      ],
    ),
    (dir_b, [tree_reveal_entry("new.mbt", "b/new.mbt", is_dir=false)]),
  ])
  let ctx_a = {
    ..test_ctx(),
    open_files: [test_file("a/old.mbt"), test_file("b/new.mbt")],
    active_file: Some(test_file("a/old.mbt")),
  }
  let (waiting_a, _) = { ..owned_state(), children, }.sync_tree_reveal(
    emit, ctx_a,
  )
  assert_true(waiting_a.tree_reveal == TreeRevealPending(old_target))
  assert_true(waiting_a.loading == [dir_a])
  // User switches to `b/new.mbt` before `a` finishes loading.
  let ctx_b = { ..ctx_a, active_file: Some(test_file("b/new.mbt")), }
  let (revealed_b, _) = waiting_a.sync_tree_reveal(emit, ctx_b)
  assert_eq(revealed_b.tree_focus, Some(new_target))
  assert_true(revealed_b.tree_reveal == TreeRevealSettled(new_target))
  // Late `DirLoaded` for `a` caches `a`, clears its loading entry, and leaves
  // focus and reveal settled on `b/new.mbt`.
  let (_, late_loaded) = update(
    emit,
    DirLoaded(owner=ctx_b.owner, epoch=ctx_b.request_epoch, path=dir_a, entries=[
      tree_reveal_entry("old.mbt", "a/old.mbt", is_dir=false),
    ]),
    revealed_b,
    ctx_b,
  )
  let (after_late, _) = late_loaded.sync_tree_reveal(emit, ctx_b)
  assert_true(after_late.children.contains(dir_a))
  assert_false(after_late.loading.contains(dir_a))
  assert_eq(after_late.tree_focus, Some(new_target))
  assert_true(after_late.tree_reveal == TreeRevealSettled(new_target))
}

///|
test "DirFailed settles pending reveal until the next explicit reveal" {
  let emit = test_emit()
  let root = @pathx.Relative::root()
  let src = @pathx.Relative("src")
  let target = @pathx.Relative("src/main.mbt")
  let children : Map[@pathx.Relative, Array[FileEntry]] = Map([
    (root, [tree_reveal_entry("src", "src", is_dir=true)]),
  ])
  let ctx = {
    ..test_ctx(),
    open_files: [test_file("src/main.mbt")],
    active_file: Some(test_file("src/main.mbt")),
  }
  let (pending, _) = { ..owned_state(), children, }.sync_tree_reveal(emit, ctx)
  assert_true(pending.tree_reveal == TreeRevealPending(target))
  assert_true(pending.loading == [src])
  let (_, failed) = update(
    emit,
    DirFailed(
      owner=ctx.owner,
      epoch=ctx.request_epoch,
      path=src,
      message=Diagnostic("Permission denied"),
    ),
    pending,
    ctx,
  )
  assert_false(failed.loading.contains(src))
  assert_true(
    failed.directory_errors.get(src) is Some(Diagnostic("Permission denied")),
  )
  assert_true(failed.tree_reveal == TreeRevealSettled(target))
  // Unrelated syncs do not retry the failed directory while reveal stays settled.
  let (settled, _) = failed.sync_tree_reveal(emit, ctx)
  assert_true(settled == failed)
  assert_false(settled.loading.contains(src))
  // Leaving the file clears reveal to inactive; explicitly returning retries `src`.
  let (inactive, _) = settled.sync_tree_reveal(emit, {
    ..ctx,
    active_file: None,
  })
  assert_true(inactive.tree_reveal == TreeRevealInactive)
  let (retrying, _) = inactive.sync_tree_reveal(emit, ctx)
  assert_true(retrying.tree_reveal == TreeRevealPending(target))
  assert_true(retrying.loading == [src])
}

///|
test "repeated directory link retries failed descendants without rereading cached root" {
  let emit = test_emit()
  let ctx = test_ctx()
  let root = @pathx.Relative::root()
  let src = @pathx.Relative("src")
  let nested = @pathx.Relative("src/nested")
  let children : Map[@pathx.Relative, Array[FileEntry]] = Map([
    (root, [tree_reveal_entry("src", "src", is_dir=true)]),
  ])
  // First click on directory link `src/nested` expands and requests `src` and
  // `src/nested` while root is already cached.
  let state = { ..owned_state(), children, }
  let (_, state) = update(emit, DirExpand(src), state, ctx)
  let (_, state) = update(emit, DirExpand(nested), state, ctx)
  let (_, state) = update(emit, RevealTreeDirectory(nested), state, ctx)
  assert_false(state.loading.contains(root))
  assert_true(state.loading == [src, nested])
  assert_true(state.tree_reveal == TreeRevealDirectoryPending(nested))
  // Both descendant reads fail; reveal settles so unrelated syncs do not retry.
  let (_, state) = update(
    emit,
    DirFailed(
      owner=ctx.owner,
      epoch=ctx.request_epoch,
      path=src,
      message=Diagnostic("Temporary error"),
    ),
    state,
    ctx,
  )
  let (_, failed) = update(
    emit,
    DirFailed(
      owner=ctx.owner,
      epoch=ctx.request_epoch,
      path=nested,
      message=Diagnostic("Temporary error"),
    ),
    state,
    ctx,
  )
  assert_true(failed.loading.is_empty())
  assert_true(failed.tree_reveal == TreeRevealDirectorySettled(nested))
  assert_true(failed.directory_errors.contains(src))
  assert_true(failed.directory_errors.contains(nested))
  // Repeating the directory link retries only the uncached failed descendants
  // without rereading the cached root.
  let (_, retry) = update(emit, DirExpand(src), failed, ctx)
  let (_, retry) = update(emit, DirExpand(nested), retry, ctx)
  let (_, retry) = update(emit, RevealTreeDirectory(nested), retry, ctx)
  assert_false(retry.loading.contains(root))
  assert_true(retry.loading == [src, nested])
  assert_true(retry.tree_reveal == TreeRevealDirectoryPending(nested))
  // Once `src` succeeds and only `src/nested` fails, a third link retries only
  // `src/nested`, sparing both cached root and cached `src`.
  let (_, partial) = update(
    emit,
    DirLoaded(owner=ctx.owner, epoch=ctx.request_epoch, path=src, entries=[
      tree_reveal_entry("nested", "src/nested", is_dir=true),
    ]),
    retry,
    ctx,
  )
  let (_, partial) = update(
    emit,
    DirFailed(
      owner=ctx.owner,
      epoch=ctx.request_epoch,
      path=nested,
      message=Diagnostic("Still unavailable"),
    ),
    partial,
    ctx,
  )
  assert_false(partial.directory_errors.contains(src))
  assert_true(partial.directory_errors.contains(nested))
  let (_, retry_leaf) = update(emit, DirExpand(src), partial, ctx)
  let (_, retry_leaf) = update(emit, DirExpand(nested), retry_leaf, ctx)
  let (_, retry_leaf) = update(
    emit,
    RevealTreeDirectory(nested),
    retry_leaf,
    ctx,
  )
  assert_false(retry_leaf.loading.contains(root))
  assert_false(retry_leaf.loading.contains(src))
  assert_true(retry_leaf.loading == [nested])
  let (_, recovered) = update(
    emit,
    DirLoaded(owner=ctx.owner, epoch=ctx.request_epoch, path=nested, entries=[]),
    retry_leaf,
    ctx,
  )
  let (revealed, _) = recovered.sync_tree_reveal(emit, ctx)
  assert_true(revealed.directory_errors.is_empty())
  assert_eq(revealed.tree_focus, Some(nested))
  assert_true(revealed.tree_reveal == TreeRevealDirectorySettled(nested))
}
