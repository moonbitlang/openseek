///|
test "picking an element immediately adds a mention and preserves the existing draft" {
  let dispatch = test_dispatch()
  let original = desktop_model()
  let original = original.replace_conversation({
    ..original.active(),
    task: "Please change this",
  })
  let (_, model) = update(
    dispatch,
    ExternalLinkClicked("https://example.test"),
    original,
  )
  let (_, selecting) = update(dispatch, Browser(Annotation(Start)), model)
  guard selecting.browser_chrome.annotation_request() is Some(request) else {
    fail("selection did not start")
  }
  let element : @protocol.BrowserElement = {
    url: "https://example.test",
    title: "Demo",
    tag: "button",
    selector: Some("#buy"),
    text: "Buy",
    html: "<button id=\"buy\">Buy</button>",
  }
  let picked : Msg = Browser(
    Annotation(Picked(request~, Ok(Selected(element)))),
  )
  let (_, attached) = update(dispatch, picked, selecting)
  assert_true(selecting.browser_chrome.annotation() is Selecting)
  assert_true(selecting.active().mentions.is_empty())
  assert_true(attached.browser_chrome.annotation() is Idle)
  assert_eq(attached.active().task, "Please change this")
  assert_eq(attached.active().mentions.length(), 1)
  assert_true(
    attached.active().mentions[0].ref_ is BrowserAnnotation(element=found) &&
    found == element,
  )
  let (_, duplicate) = update(dispatch, picked, attached)
  assert_eq(duplicate.active().mentions.length(), 1)
}

///|
test "closing the panel or switching conversation drops a pending browser annotation" {
  let dispatch = test_dispatch()
  let (_, model) = update(
    dispatch,
    ExternalLinkClicked("https://example.test"),
    desktop_model(),
  )
  let (_, selecting) = update(dispatch, Browser(Annotation(Start)), model)
  assert_true(selecting.browser_chrome.annotation() is Selecting)
  let (_, closed) = update(dispatch, ToggleRightPanel, selecting)
  assert_true(closed.browser_chrome.annotation() is Idle)
  let (_, switched) = reconcile_browser_and_preview(dispatch, {
    ..selecting,
    active_session: "another-chat",
  })
  assert_true(switched.browser_chrome.annotation() is Idle)
  assert_true(selecting.browser_chrome.annotation() is Selecting)
}
