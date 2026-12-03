///|
test "Cloud client browser opens and displays only in its owning account and session" {
  let model = integrated_cloud_model()
  let requested = CloudBrowserOpenRequested(
    account="fixture-user",
    request="open-a",
    session="cloud-a",
    url="https://example.test/",
  )
  let (_, opened) = update(test_dispatch(), requested, model)
  let id = @dock.active_browser(opened.dock_state()).unwrap()
  assert_eq(desired_browser_view(opened), Some(id))
  assert_eq(
    @preview.page(opened.preview, id).unwrap().url,
    Some("https://example.test/"),
  )
  let (_, elsewhere) = update(
    test_dispatch(),
    CloudBrowserOpenRequested(
      account="fixture-user",
      request="open-b",
      session="cloud-b",
      url="https://other.test/",
    ),
    opened,
  )
  assert_eq(@dock.active_browser(elsewhere.dock_state()), Some(id))
  assert_eq(
    @dock.active_browser(
      elsewhere.dock_state_for(
        @interop.Cloud(account="fixture-user", session="cloud-b"),
      ),
    ),
    Some(id + 1),
  )
  let (_, retired) = update(test_dispatch(), requested, {
    ..model,
    account: None,
  })
  assert_true(retired.preview == model.preview)
  let closed = { ..opened, preview: @preview.close_page(opened.preview, id), }
  assert_eq(desired_browser_view(closed), None)
}
