///|
fn test_conversations(
  count : Int32,
  active_index? : Int32,
  pinned_index? : Int32,
) -> Array[@conversation.Input] {
  let conversations : Array[@conversation.Input] = []
  for index = 0; index < count; index = index + 1 {
    let id = index.to_string()
    conversations.push({
      id: @conversation.Id(
        source=@conversation.OpenSeekLive,
        channel="local",
        conversation=id,
      ),
      title: id,
      label: "Chat \{id}",
      nested: true,
      active: active_index == Some(index),
      pinned: pinned_index == Some(index),
      loading: false,
      load_failed: false,
      running: false,
      openable: true,
      rename: None,
      origin: None,
      worktree: None,
      run_mark: @conversation.NoRunMark,
      pull_request: None,
      trailing: [],
    })
  }
  conversations
}

///|
test "a conversation being renamed stays in the compact preview" {
  let row = test_conversations(1)[0]
  assert_false(stays_visible(row))
  assert_true(
    stays_visible({
      ..row,
      rename: Some({ draft: "Renamed", saving: false, scope: None, }),
    }),
  )
}

///|
test "show more skips an active chat that was already visible" {
  let rows = test_conversations(20, active_index=7)
  assert_eq(next_preview_limit(PreviewLimit, rows), 13)
}

///|
test "show more keeps the limit when only the active chat follows the pinned preview" {
  let rows = test_conversations(7, pinned_index=0, active_index=6)
  assert_eq(next_preview_limit(PreviewLimit, rows), PreviewLimit)
}

///|
test "a pinned conversation stays in the compact preview and show more skips it" {
  let row = test_conversations(1)[0]
  assert_false(stays_visible(row))
  assert_true(stays_visible({ ..row, pinned: true, }))
  let rows = test_conversations(20, pinned_index=6)
  let next = next_preview_limit(PreviewLimit, rows)
  assert_eq(next, 12)
  assert_eq(preview_cutoff(next, rows), 13)
}

///|
test "five or more pinned conversations still preserve unpinned preview slots" {
  let rows = test_conversations(20).mapi((index, row) => {
    ..row,
    pinned: index < 6,
  })
  // Six pinned rows plus PreviewLimit (5) unpinned rows are shown initially.
  assert_eq(preview_cutoff(PreviewLimit, rows), 11)
  // Clicking Show more reveals seven additional unpinned rows beyond those 11.
  let next = next_preview_limit(PreviewLimit, rows)
  assert_eq(preview_cutoff(next, rows), 18)
}

///|
/// The regression behind this state shape: folding the project you are
/// inside must take effect immediately, not silently arm a fold that fires
/// when the activation later moves away.
test "folding the active project folds it immediately and stays put" {
  let active = Some("desktop-a")
  let folded = Fold::Open.toggle(active)
  assert_true(folded.is_folded(active))
  assert_true(folded.is_folded(None))
  assert_false(folded.is_folded(Some("desktop-b")))
}

///|
test "a fold made outside the branch is revealed by any activation" {
  let folded = Fold::Open.toggle(None)
  assert_true(folded.is_folded(None))
  assert_false(folded.is_folded(Some("desktop-a")))
}

///|
test "toggling a revealed branch folds what the user sees" {
  let folded = Fold::Open.toggle(None)
  let active = Some("desktop-a")
  assert_false(folded.is_folded(active))
  assert_true(folded.toggle(active).is_folded(active))
}

///|
test "inherited persisted fold starts folded when inactive and reveals on activation" {
  let active = Some("desktop-a")
  assert_false(Fold::Inherit.is_folded(None, initial_folded=false))
  assert_true(Fold::Inherit.is_folded(None, initial_folded=true))
  assert_false(Fold::Inherit.is_folded(active, initial_folded=true))
  // Unfolding a persisted folded branch opens it explicitly.
  let opened = Fold::Inherit.toggle(None, initial_folded=true)
  assert_false(opened.is_folded(None, initial_folded=true))
  // Folding an active branch that was auto-revealed stamps the current activation.
  let refolded = Fold::Inherit.toggle(active, initial_folded=true)
  assert_true(refolded.is_folded(active, initial_folded=true))
  assert_false(refolded.is_folded(Some("desktop-b"), initial_folded=true))
}

///|
test "expanded preview_limit persists independently of fold and unfold transitions" {
  let rows = test_conversations(20)
  let initial_visible = preview_visibility(PreviewLimit, rows)
  assert_true(initial_visible(4))
  assert_false(initial_visible(5))
  let expanded = next_preview_limit(PreviewLimit, rows)
  assert_eq(expanded, 12)
  let folded = Fold::Open.toggle(None)
  assert_true(folded.is_folded(None))
  let unfolded = folded.toggle(None)
  assert_false(unfolded.is_folded(None))
  // Folding and unfolding never alters the expanded preview limit or visibility.
  let visible_after_unfold = preview_visibility(expanded, rows)
  assert_true(visible_after_unfold(11))
  assert_false(visible_after_unfold(12))
  assert_eq(next_preview_limit(expanded, rows), 19)
}
