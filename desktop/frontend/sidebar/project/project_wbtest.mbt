///|
fn test_conversations(
  count : Int32,
  active_index? : Int32,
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
      loading: false,
      load_failed: false,
      running: false,
      openable: true,
      rename: None,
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
