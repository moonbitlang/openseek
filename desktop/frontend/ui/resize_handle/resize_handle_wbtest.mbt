///|
test "axis metadata and keyboard step direction" {
  assert_eq(Col.attr_value(), "col")
  assert_eq(Row.attr_value(), "row")
  assert_eq(Col.aria_orientation(), "vertical")
  assert_eq(Row.aria_orientation(), "horizontal")
  assert_eq(Col.key_delta("ArrowLeft", 24), Some(-24))
  assert_eq(Col.key_delta("ArrowRight", 24), Some(24))
  assert_eq(Col.key_delta("ArrowUp", 24), None)
  assert_eq(Row.key_delta("ArrowUp", 24), Some(-24))
  assert_eq(Row.key_delta("ArrowDown", 24), Some(24))
  assert_eq(Row.key_delta("ArrowLeft", 24), None)
}

///|
test "keyboard extent delta negates for end-anchored panes" {
  let start_col = Spec(
    axis=Col,
    container=".app",
    edge=Start,
    property="--sidebar-width",
    min_px=220.0,
    reserve_px=360.0,
  )
  let end_col = Spec(
    axis=Col,
    container=".content",
    edge=End,
    property="--editor-width",
    min_px=360.0,
    reserve_px=240.0,
  )
  let start_row = Spec(
    axis=Row,
    container="#review-git-layout",
    edge=Start,
    property="--review-changes-height",
    min_px=96.0,
    reserve_px=96.0,
  )
  let end_row = Spec(
    axis=Row,
    container=".content",
    edge=End,
    property="--terminal-height",
    min_px=180.0,
    reserve_px=180.0,
  )
  assert_eq(start_col.key_extent_delta("ArrowRight", 24), Some(24))
  assert_eq(start_col.key_extent_delta("ArrowLeft", 24), Some(-24))
  assert_eq(end_col.key_extent_delta("ArrowRight", 24), Some(-24))
  assert_eq(end_col.key_extent_delta("ArrowLeft", 24), Some(24))
  assert_eq(start_row.key_extent_delta("ArrowDown", 24), Some(24))
  assert_eq(start_row.key_extent_delta("ArrowUp", 24), Some(-24))
  assert_eq(end_row.key_extent_delta("ArrowDown", 24), Some(-24))
  assert_eq(end_row.key_extent_delta("ArrowUp", 24), Some(24))
}

///|
test "px spec clamps in-range, inclusive bounds, narrow containers, and truncates" {
  let spec = Spec(
    axis=Col,
    container=".content",
    edge=End,
    property="--editor-width",
    min_px=100.0,
    reserve_px=200.0,
  )
  assert_eq(
    spec.format_extent(raw_px=300.0, container_px=700.0, root_font_px=15.0),
    "300px",
  )
  assert_eq(
    spec.format_extent(raw_px=40.0, container_px=700.0, root_font_px=15.0),
    "100px",
  )
  assert_eq(
    spec.format_extent(raw_px=900.0, container_px=700.0, root_font_px=15.0),
    "500px",
  )
  // Inclusive bounds
  assert_eq(
    spec.format_extent(raw_px=100.0, container_px=700.0, root_font_px=15.0),
    "100px",
  )
  assert_eq(
    spec.format_extent(raw_px=500.0, container_px=700.0, root_font_px=15.0),
    "500px",
  )
  // Floor outranks ceiling when container is too narrow (250 - 200 = 50 < 100)
  assert_eq(
    spec.format_extent(raw_px=900.0, container_px=250.0, root_font_px=15.0),
    "100px",
  )
  assert_eq(
    spec.format_extent(raw_px=10.0, container_px=250.0, root_font_px=15.0),
    "100px",
  )
  // Fractional truncation toward zero
  assert_eq(
    spec.format_extent(raw_px=300.9, container_px=700.0, root_font_px=15.0),
    "300px",
  )
}

///|
test "rem spec scales against root font size and respects max_px and reserve_px" {
  let spec = Spec(
    axis=Col,
    container=".app",
    edge=Start,
    property="--sidebar-width",
    min_px=220.0,
    max_px=480.0,
    reserve_px=360.0,
    unit=Rem(base_px=15.0),
  )
  // At default 15px root font size, 300px -> 20rem
  assert_eq(
    spec.format_extent(raw_px=300.0, container_px=1200.0, root_font_px=15.0),
    "20rem",
  )
  // Capped at max_px / base_px = 480 / 15 = 32rem
  assert_eq(
    spec.format_extent(raw_px=600.0, container_px=1200.0, root_font_px=15.0),
    "32rem",
  )
  // Capped by reserve_px when container is tighter: (720 - 360) / 15 = 24rem
  assert_eq(
    spec.format_extent(raw_px=450.0, container_px=720.0, root_font_px=15.0),
    "24rem",
  )
  // Narrow window falls back to min_px / base_px = 220 / 15
  assert_eq(
    spec.format_extent(raw_px=450.0, container_px=400.0, root_font_px=15.0),
    "\{220.0 / 15.0}rem",
  )
  // Larger root font size (20px) converts raw px with current font size: 400 / 20 = 20rem
  assert_eq(
    spec.format_extent(raw_px=400.0, container_px=1600.0, root_font_px=20.0),
    "20rem",
  )
}

///|
test "spec property target defaults to root and accepts container" {
  let root_spec = Spec(
    axis=Col,
    container=".content",
    edge=End,
    property="--editor-width",
    min_px=360.0,
    reserve_px=240.0,
  )
  let container_spec = Spec(
    axis=Row,
    container=".content",
    edge=End,
    property="--terminal-height",
    target=Container,
    min_px=180.0,
    reserve_px=180.0,
  )
  assert_eq(root_spec.target, Root)
  assert_eq(container_spec.target, Container)
}
