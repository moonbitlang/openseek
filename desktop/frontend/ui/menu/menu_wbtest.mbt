///|
fn assert_pos(
  pos : Position,
  left~ : Int32,
  top~ : Int32,
  side~ : Side,
  align~ : Align,
) -> Unit raise {
  @debug.assert_eq(pos.left, left)
  @debug.assert_eq(pos.top, top)
  @debug.assert_eq(pos.side, side)
  @debug.assert_eq(pos.align, align)
}

///|
test "compute_point_position places menu at pointer when within viewport" {
  let viewport : Rect = { left: 0.0, top: 0.0, width: 1000.0, height: 800.0, }
  let pos = compute_point_position(
    x=120,
    y=200,
    menu_width=180.0,
    menu_height=160.0,
    viewport~,
  )
  assert_pos(pos, left=120, top=200, side=Bottom, align=Start)
}

///|
test "compute_point_position flips left and up near bottom-right corner" {
  let viewport : Rect = { left: 0.0, top: 0.0, width: 800.0, height: 600.0, }
  let pos = compute_point_position(
    x=760,
    y=540,
    menu_width=180.0,
    menu_height=160.0,
    viewport~,
  )
  assert_pos(pos, left=580, top=380, side=Top, align=End)
}

///|
test "compute_point_position clamps oversized menu and respects visualViewport offset" {
  let viewport : Rect = { left: 20.0, top: 40.0, width: 200.0, height: 150.0, }
  let pos = compute_point_position(
    x=10,
    y=10,
    menu_width=240.0,
    menu_height=180.0,
    viewport~,
    margin=8,
  )
  assert_pos(pos, left=28, top=48, side=Bottom, align=Start)
}

///|
test "compute_element_position aligns Start, Center, and End with offsets" {
  let viewport : Rect = { left: 0.0, top: 0.0, width: 1000.0, height: 800.0, }
  let anchor : Rect = { left: 300.0, top: 100.0, width: 80.0, height: 32.0, }
  let start_pos = compute_element_position(
    anchor~,
    menu_width=160.0,
    menu_height=120.0,
    viewport~,
    placement=default_placement(side=Bottom, align=Start, side_offset=4),
  )
  assert_pos(start_pos, left=300, top=136, side=Bottom, align=Start)

  let center_pos = compute_element_position(
    anchor~,
    menu_width=160.0,
    menu_height=120.0,
    viewport~,
    placement=default_placement(side=Bottom, align=Center, side_offset=6),
  )
  assert_pos(center_pos, left=260, top=138, side=Bottom, align=Center)

  let end_pos = compute_element_position(
    anchor~,
    menu_width=160.0,
    menu_height=120.0,
    viewport~,
    placement=default_placement(
      side=Bottom,
      align=End,
      side_offset=4,
      align_offset=-2,
    ),
  )
  assert_pos(end_pos, left=218, top=136, side=Bottom, align=End)
}

///|
test "compute_element_position flips vertically and horizontally on overflow" {
  let viewport : Rect = { left: 0.0, top: 0.0, width: 800.0, height: 600.0, }
  let bottom_anchor : Rect = {
    left: 100.0,
    top: 520.0,
    width: 40.0,
    height: 30.0,
  }
  let flipped_up = compute_element_position(
    anchor=bottom_anchor,
    menu_width=160.0,
    menu_height=120.0,
    viewport~,
    placement=default_placement(side=Bottom, align=Start, side_offset=4),
  )
  assert_pos(flipped_up, left=100, top=396, side=Top, align=Start)

  let right_anchor : Rect = {
    left: 720.0,
    top: 200.0,
    width: 40.0,
    height: 30.0,
  }
  let flipped_left = compute_element_position(
    anchor=right_anchor,
    menu_width=160.0,
    menu_height=120.0,
    viewport~,
    placement=default_placement(side=Right, align=Start, side_offset=6),
  )
  assert_pos(flipped_left, left=554, top=200, side=Left, align=Start)
}

///|
test "next_enabled_index handles wrapping, initial focus, and empty lists" {
  @debug.assert_eq(next_enabled_index(None, 0, 1), None)
  @debug.assert_eq(next_enabled_index(None, 3, 1), Some(0))
  @debug.assert_eq(next_enabled_index(None, 3, -1), Some(2))
  @debug.assert_eq(next_enabled_index(Some(0), 3, 1), Some(1))
  @debug.assert_eq(next_enabled_index(Some(2), 3, 1), Some(0))
  @debug.assert_eq(next_enabled_index(Some(0), 3, -1), Some(2))
  @debug.assert_eq(next_enabled_index(Some(0), 1, 1), Some(0))
  @debug.assert_eq(next_enabled_index(Some(0), 1, -1), Some(0))
}

///|
test "update_model handles Element and Point open, switch, toggle, focus_last, and idempotent close" {
  let focus_target = Ref(None)
  let transitions : Array[Bool] = []
  let on_open_change : ((Bool) -> @cmd.Cmd)? = Some(open => {
    transitions.push(open)
    @cmd.none
  })
  let m0 : Model[String] = initial_model()

  // Closing while closed is an idempotent no-op.
  let (m_closed, _) = update_model(
    content_id="m-content",
    focus_target~,
    on_open_change~,
    m0,
    Close(restore_focus=true),
  )
  @debug.assert_eq(m_closed.session is None, true)
  @debug.assert_eq(transitions, [])

  // ToggleElement opens row-1 anchored to btn-1 and notifies true.
  let (m1, _) = update_model(
    content_id="m-content",
    focus_target~,
    on_open_change~,
    m0,
    ToggleElement(
      target="row-1",
      element_id="btn-1",
      placement=default_placement(side=Bottom, align=End),
    ),
  )
  guard m1.session is Some(s1) else { fail("expected open session") }
  @debug.assert_eq(s1.target, "row-1")
  @debug.assert_eq(s1.anchor, Element("btn-1"))
  @debug.assert_eq(s1.toggle_id, Some("btn-1"))
  @debug.assert_eq(s1.rev, 1)
  @debug.assert_eq(transitions, [true])

  // Switching directly to row-2 via Point keeps menu open without duplicate notification.
  let (m2, _) = update_model(
    content_id="m-content",
    focus_target~,
    on_open_change~,
    m1,
    Open(
      target="row-2",
      anchor=Point(240, 310),
      toggle_id=None,
      placement=default_placement(margin=8),
      focus_last=true,
    ),
  )
  guard m2.session is Some(s2) else { fail("expected open session") }
  @debug.assert_eq(s2.target, "row-2")
  @debug.assert_eq(s2.anchor, Point(240, 310))
  @debug.assert_eq(s2.toggle_id, None)
  @debug.assert_eq(s2.rev, 2)
  @debug.assert_eq(transitions, [true])

  // Toggling a different button switches to btn-2.
  let (m3, _) = update_model(
    content_id="m-content",
    focus_target~,
    on_open_change~,
    m2,
    ToggleElement(
      target="row-2",
      element_id="btn-2",
      placement=default_placement(),
    ),
  )
  guard m3.session is Some(s3) else { fail("expected open session") }
  @debug.assert_eq(s3.anchor, Element("btn-2"))
  @debug.assert_eq(s3.rev, 3)
  @debug.assert_eq(transitions, [true])

  // Toggling the same button closes and notifies false.
  let (m4, _) = update_model(
    content_id="m-content",
    focus_target~,
    on_open_change~,
    m3,
    ToggleElement(
      target="row-2",
      element_id="btn-2",
      placement=default_placement(),
    ),
  )
  @debug.assert_eq(m4.session is None, true)
  @debug.assert_eq(m4.next_rev, 3)
  @debug.assert_eq(transitions, [true, false])
}

///|
test "Reposition preserves the session and an element anchor alone does not toggle" {
  let focus_target = Ref(None)
  let m0 : Model[String] = initial_model()
  let (m_open, _) = update_model(
    content_id="m-content",
    focus_target~,
    on_open_change=None,
    m0,
    Open(
      target="s1",
      anchor=Element("btn-s1"),
      toggle_id=None,
      placement=default_placement(),
      focus_last=false,
    ),
  )
  let (m_repositioned, _) = update_model(
    content_id="m-content",
    focus_target~,
    on_open_change=None,
    m_open,
    Reposition,
  )
  @debug.assert_eq(m_repositioned == m_open, true)
  // A keyboard context menu uses the row for placement, not as a toggle.
  guard m_repositioned.session is Some(context) else {
    fail("expected context menu")
  }
  @debug.assert_eq(context.toggle_id, None)
  let (m_button, _) = update_model(
    content_id="m-content",
    focus_target~,
    on_open_change=None,
    m_repositioned,
    ToggleElement(
      target="s1",
      element_id="btn-s1",
      placement=default_placement(),
    ),
  )
  guard m_button.session is Some(button) else { fail("expected button menu") }
  @debug.assert_eq(button.anchor, context.anchor)
  @debug.assert_eq(button.toggle_id, Some("btn-s1"))
}
