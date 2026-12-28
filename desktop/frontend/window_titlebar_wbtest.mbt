///|
// language = javascript
extern "js" fn titlebar_test_element(
  in_titlebar : Bool,
  excluded : Bool,
) -> @dom.Element =
  #| (inTitlebar, excluded) => ({
  #|   closest(selector) {
  #|     if (selector === ".sidebar-header, .topbar, .editor-tabsbar") {
  #|       return inTitlebar ? this : null;
  #|     }
  #|     if (selector === "button, a, input, textarea, select, [role=button], [contenteditable=true], .editor-tab, .dock-menu") {
  #|       return excluded ? this : null;
  #|     }
  #|     return null;
  #|   },
  #| })

///|
test "window zoom gesture accepts chrome and excludes controls and popups" {
  assert_true(
    is_window_titlebar_double_click_target(titlebar_test_element(true, false)),
  )
  assert_false(
    is_window_titlebar_double_click_target(titlebar_test_element(true, true)),
  )
  assert_false(
    is_window_titlebar_double_click_target(titlebar_test_element(false, false)),
  )
}

///|
fn titlebar_area_rejected(value : @js.Value) -> Bool {
  let decoded : Result[TitlebarArea?, InvalidTitlebarArea] = Ok(
    decode_titlebar_area(value),
  ) catch {
    error => Err(error)
  }
  decoded is Err(InvalidTitlebarArea)
}

///|
fn titlebar_area_object(
  x : Double,
  y : Double,
  width : Double,
  height : Double,
) -> @js.Value {
  let rect = @js.Object::new().to_value()
  rect.set_with_string("x", x)
  rect.set_with_string("y", y)
  rect.set_with_string("width", width)
  rect.set_with_string("height", height)
  rect
}

///|
test "decode_titlebar_area accepts null and valid rectangles and rejects malformed values" {
  assert_true(decode_titlebar_area(@js.Value::from_json(null)) is None)
  guard decode_titlebar_area(
      @js.Value::from_json({ "x": 78, "y": 0, "width": 1122, "height": 38 }),
    )
    is Some(area) else {
    fail("expected valid titlebar area")
  }
  assert_eq(area.x, 78.0)
  assert_eq(area.y, 0.0)
  assert_eq(area.width, 1122.0)
  assert_eq(area.height, 38.0)
  guard decode_titlebar_area(titlebar_area_object(0.0, 0.0, 1.0, 1.0))
    is Some(minimal) else {
    fail("expected boundary titlebar area")
  }
  assert_eq(minimal.x, 0.0)
  assert_eq(minimal.y, 0.0)
  assert_eq(minimal.width, 1.0)
  assert_eq(minimal.height, 1.0)
  let missing_value : @js.Value = @js.Object::new()
    .to_value()
    .get_with_string("missing")
  let invalid : Array[@js.Value] = [
    missing_value,
    @js.Value::from_json(true),
    @js.Value::from_json(42),
    @js.Value::from_json("rect"),
    @js.Value::from_json([]),
    @js.Value::from_json({}),
    @js.Value::from_json({ "x": 0, "y": 0, "width": 100 }),
    @js.Value::from_json({ "x": 0, "y": 0, "width": "100", "height": 38 }),
    @js.Value::from_json({ "x": null, "y": 0, "width": 100, "height": 38 }),
    titlebar_area_object(-1.0, 0.0, 100.0, 38.0),
    titlebar_area_object(0.0, -1.0, 100.0, 38.0),
    titlebar_area_object(0.0, 0.0, 0.0, 38.0),
    titlebar_area_object(0.0, 0.0, -10.0, 38.0),
    titlebar_area_object(0.0, 0.0, 100.0, 0.0),
    titlebar_area_object(0.0, 0.0, 100.0, -10.0),
    titlebar_area_object(0.0 / 0.0, 0.0, 100.0, 38.0),
    titlebar_area_object(0.0, 1.0 / 0.0, 100.0, 38.0),
    titlebar_area_object(0.0, 0.0, -1.0 / 0.0, 38.0),
  ]
  for value in invalid {
    assert_true(titlebar_area_rejected(value))
  }
}
