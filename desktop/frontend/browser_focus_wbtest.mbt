///|
test "returning focus preserves browser geometry, annotation, and composer draft" {
  let dispatch = test_dispatch()
  let original = desktop_model()
  let original = original.replace_conversation({
    ..original.active(),
    task: "Keep this draft",
  })
  let (_, opened) = update(
    dispatch,
    ExternalLinkClicked("https://example.test"),
    original,
  )
  let (_, placed) = update(
    dispatch,
    Browser(PaneMeasured(rect={ x: 800, y: 100, width: 400, height: 600, })),
    opened,
  )
  let (_, selecting) = update(dispatch, Browser(Annotation(Start)), placed)
  let (_, blurred) = update(
    dispatch,
    WindowFocusChanged(false, at_ms=100.0),
    selecting,
  )
  let (_, focused) = update(
    dispatch,
    WindowFocusChanged(true, at_ms=200.0),
    blurred,
  )
  let (_, repeated) = update(
    dispatch,
    WindowFocusChanged(true, at_ms=200.0),
    blurred,
  )
  assert_true(focused == repeated)
  assert_true(focused.window_focused)
  assert_false(blurred.window_focused)
  assert_true(focused.browser_chrome == selecting.browser_chrome)
  assert_true(focused.browser_chrome.shown() == placed.browser_chrome.shown())
  assert_true(focused.browser_chrome.rect() == placed.browser_chrome.rect())
  assert_eq(focused.active().task, "Keep this draft")
}
