///|
priv enum BackdropMsg {
  PointerDown(Bool)
  Click(Bool)
  Cancel
}

///|
fn update_backdrop(armed : Bool, msg : BackdropMsg) -> (Bool, Bool) {
  match msg {
    PointerDown(outside) => (outside, false)
    Click(outside) => (false, armed && outside)
    Cancel => (false, true)
  }
}

///|
fn closedby_attr(close_on_escape~ : Bool, close_on_backdrop~ : Bool) -> String {
  match (close_on_escape, close_on_backdrop) {
    (true, true) => "any"
    (true, false) => "closerequest"
    (false, _) => "none"
  }
}

///|
fn is_point_outside_rect(
  x~ : Double,
  y~ : Double,
  left~ : Double,
  top~ : Double,
  width~ : Double,
  height~ : Double,
) -> Bool {
  if width <= 0.0 || height <= 0.0 {
    return false
  }
  x < left || x > left + width || y < top || y > top + height
}

///|
test "closedby_attr maps escape and backdrop dismissal policies" {
  @debug.assert_eq(
    closedby_attr(close_on_escape=true, close_on_backdrop=true),
    "any",
  )
  @debug.assert_eq(
    closedby_attr(close_on_escape=true, close_on_backdrop=false),
    "closerequest",
  )
  @debug.assert_eq(
    closedby_attr(close_on_escape=false, close_on_backdrop=true),
    "none",
  )
  @debug.assert_eq(
    closedby_attr(close_on_escape=false, close_on_backdrop=false),
    "none",
  )
}

///|
test "is_point_outside_rect distinguishes backdrop clicks from dialog clicks" {
  // Dialog occupying [100, 500] x [80, 380].
  @debug.assert_eq(
    is_point_outside_rect(
      x=250.0,
      y=200.0,
      left=100.0,
      top=80.0,
      width=400.0,
      height=300.0,
    ),
    false,
  )
  // Edges count as inside the dialog box.
  @debug.assert_eq(
    is_point_outside_rect(
      x=100.0,
      y=80.0,
      left=100.0,
      top=80.0,
      width=400.0,
      height=300.0,
    ),
    false,
  )
  @debug.assert_eq(
    is_point_outside_rect(
      x=500.0,
      y=380.0,
      left=100.0,
      top=80.0,
      width=400.0,
      height=300.0,
    ),
    false,
  )
  // Outside on each side.
  @debug.assert_eq(
    is_point_outside_rect(
      x=99.0,
      y=200.0,
      left=100.0,
      top=80.0,
      width=400.0,
      height=300.0,
    ),
    true,
  )
  @debug.assert_eq(
    is_point_outside_rect(
      x=501.0,
      y=200.0,
      left=100.0,
      top=80.0,
      width=400.0,
      height=300.0,
    ),
    true,
  )
  @debug.assert_eq(
    is_point_outside_rect(
      x=250.0,
      y=79.0,
      left=100.0,
      top=80.0,
      width=400.0,
      height=300.0,
    ),
    true,
  )
  @debug.assert_eq(
    is_point_outside_rect(
      x=250.0,
      y=381.0,
      left=100.0,
      top=80.0,
      width=400.0,
      height=300.0,
    ),
    true,
  )
  // Zero-sized rect (e.g. unlaid-out / closed dialog) never triggers dismiss.
  @debug.assert_eq(
    is_point_outside_rect(
      x=0.0,
      y=0.0,
      left=0.0,
      top=0.0,
      width=0.0,
      height=0.0,
    ),
    false,
  )
}

///|
test "update_backdrop dismisses only when pointerdown and click both land outside" {
  let (armed, dismiss1) = update_backdrop(false, PointerDown(true))
  @debug.assert_eq(armed, true)
  @debug.assert_eq(dismiss1, false)

  let (disarmed, dismiss2) = update_backdrop(armed, Click(true))
  @debug.assert_eq(disarmed, false)
  @debug.assert_eq(dismiss2, true)

  // Dragging from inside the dialog onto the backdrop must not dismiss.
  let (inside, dismiss3) = update_backdrop(false, PointerDown(false))
  @debug.assert_eq(inside, false)
  @debug.assert_eq(dismiss3, false)
  let (after_drag, dismiss4) = update_backdrop(inside, Click(true))
  @debug.assert_eq(after_drag, false)
  @debug.assert_eq(dismiss4, false)

  // Native closedby="any" emits cancel before click on the same backdrop
  // gesture: Cancel disarms armed state so the trailing Click does not
  // dispatch on_close a second time.
  let (rearmed, _) = update_backdrop(false, PointerDown(true))
  @debug.assert_eq(rearmed, true)
  let (after_cancel, dismiss5) = update_backdrop(rearmed, Cancel)
  @debug.assert_eq(after_cancel, false)
  @debug.assert_eq(dismiss5, true)
  let (after_trailing_click, dismiss6) = update_backdrop(
    after_cancel,
    Click(true),
  )
  @debug.assert_eq(after_trailing_click, false)
  @debug.assert_eq(dismiss6, false)
}
