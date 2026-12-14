///|
fn project_band(root : String, midpoint : Double) -> ProjectBand {
  {
    id: @project.Id(source="openseek.projects", channel="local", root~),
    midpoint,
  }
}

///|
test "resolve_project_drop maps pointer Y to insertion placement and treats current slot as no-op" {
  let a = project_band("/a", 50.0)
  let b = project_band("/b", 150.0)
  let c = project_band("/c", 250.0)
  let bands = [a, b, c]

  // Dragging C up over B and A.
  assert_eq(resolve_project_drop(bands, c.id, 300.0), None)
  assert_eq(resolve_project_drop(bands, c.id, 200.0), None)
  assert_eq(resolve_project_drop(bands, c.id, 149.0), Some((b.id, Before)))
  assert_eq(resolve_project_drop(bands, c.id, 49.0), Some((a.id, Before)))

  // Dragging A down over B and C.
  assert_eq(resolve_project_drop(bands, a.id, 40.0), None)
  assert_eq(resolve_project_drop(bands, a.id, 100.0), None)
  assert_eq(resolve_project_drop(bands, a.id, 151.0), Some((b.id, After)))
  assert_eq(resolve_project_drop(bands, a.id, 260.0), Some((c.id, After)))

  // Dragging middle item B either up before A or down after C.
  assert_eq(resolve_project_drop(bands, b.id, 40.0), Some((a.id, Before)))
  assert_eq(resolve_project_drop(bands, b.id, 100.0), None)
  assert_eq(resolve_project_drop(bands, b.id, 200.0), None)
  assert_eq(resolve_project_drop(bands, b.id, 260.0), Some((c.id, After)))

  // Fewer than two projects or unknown dragged id produces no drop target.
  assert_eq(resolve_project_drop([a], a.id, 10.0), None)
  assert_eq(
    resolve_project_drop(
      bands,
      @project.Id(source="openseek.projects", channel="local", root="/other"),
      10.0,
    ),
    None,
  )
}

///|
test "auto_scroll_delta activates only inside top and bottom edge bands" {
  assert_true(auto_scroll_delta(100.0, top=100.0, bottom=500.0) < 0.0)
  assert_eq(auto_scroll_delta(136.0, top=100.0, bottom=500.0), 0.0)
  assert_eq(auto_scroll_delta(300.0, top=100.0, bottom=500.0), 0.0)
  assert_eq(auto_scroll_delta(464.0, top=100.0, bottom=500.0), 0.0)
  assert_true(auto_scroll_delta(495.0, top=100.0, bottom=500.0) > 0.0)
  assert_eq(auto_scroll_delta(100.0, top=200.0, bottom=200.0), 0.0)
}
