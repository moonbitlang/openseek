///|
fn markdown_viewer_fold_test_source(alpha : String) -> String {
  (
    // language = markdown
    #|# Folding fixture
    #|
    #|intro paragraph
    #|
    #|## Alpha
    #|
  ) +
  alpha +
  (
    // language = markdown
    #|
    #|
    #|## Beta
    #|
    #|beta prose
    #|
    #|### Deep
    #|
    #|deep one
    #|
    #|deep two
    #|
    #|deep three
    #|
    #|deep four
    #|
    #|deep five
    #|
    #|deep six
    #|
  )
}

///|
/// A fold state seeded exactly as a fresh attachment seeds it.
fn markdown_viewer_fold_test_state(
  source : String,
) -> MarkdownViewerWidgetFoldState {
  let fold = MarkdownViewerWidgetFoldState()
  fold.reset(@markdown_core.render_markdown(source).projection, source)
  fold
}

///|
/// Collapse flags in document order, one per section.
fn MarkdownViewerWidgetFoldState::collapsed_flags(
  self : MarkdownViewerWidgetFoldState,
) -> Array[Bool] {
  self.section_keys.map(key => {
    self.records.get(key) is Some(record) && record.collapsed
  })
}

///|
fn MarkdownViewerWidgetFoldState::set_collapsed(
  self : MarkdownViewerWidgetFoldState,
  section_index : Int32,
  collapsed : Bool,
) -> Unit raise {
  guard self.records.get(self.section_keys[section_index]) is Some(record) else {
    fail("missing fold record for section \{section_index}")
  }
  record.collapsed = collapsed
}

///|
test "saved folding round-trips onto a fresh attachment of the same source" {
  let source = markdown_viewer_fold_test_source("alpha prose")
  let fold = markdown_viewer_fold_test_state(source)
  // Fixture, Alpha, Beta, Deep: only the bulky depth-3 section auto-folds.
  assert_eq(fold.collapsed_flags(), [false, false, false, true])
  fold.set_collapsed(3, false)
  fold.set_collapsed(1, true)
  let saved = fold.save()
  let reattached = markdown_viewer_fold_test_state(source)
  assert_eq(reattached.collapsed_flags(), [false, false, false, true])
  assert_true(reattached.restore(saved))
  assert_eq(reattached.collapsed_flags(), [false, true, false, false])
  // Saving again from the restored state yields the same decisions.
  assert_eq(reattached.save(), saved)
}

///|
test "saved folding from changed content leaves the default folding" {
  let fold = markdown_viewer_fold_test_state(
    markdown_viewer_fold_test_source("alpha prose"),
  )
  fold.set_collapsed(3, false)
  fold.set_collapsed(1, true)
  let saved = fold.save()
  // Same headings and the same length, different text.
  let changed = markdown_viewer_fold_test_state(
    markdown_viewer_fold_test_source("alpha prise"),
  )
  assert_false(changed.restore(saved))
  assert_eq(changed.collapsed_flags(), [false, false, false, true])
  let longer = markdown_viewer_fold_test_state(
    markdown_viewer_fold_test_source("alpha prose, edited"),
  )
  assert_false(longer.restore(saved))
  assert_eq(longer.collapsed_flags(), [false, false, false, true])
}
