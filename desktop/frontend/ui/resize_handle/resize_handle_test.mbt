///|
test "clamp_px keeps in-range values and clamps outside bounds" {
  assert_eq(@resize_handle.clamp_px(300.0, floor=100.0, max=500.0), 300)
  assert_eq(@resize_handle.clamp_px(40.0, floor=100.0, max=500.0), 100)
  assert_eq(@resize_handle.clamp_px(900.0, floor=100.0, max=500.0), 500)
}

///|
test "clamp_px bounds are inclusive" {
  assert_eq(@resize_handle.clamp_px(100.0, floor=100.0, max=500.0), 100)
  assert_eq(@resize_handle.clamp_px(500.0, floor=100.0, max=500.0), 500)
}

///|
test "clamp_size lets floor win when ceiling falls below floor" {
  assert_eq(@resize_handle.clamp_size(900.0, floor=360.0, max=200.0), 360.0)
  assert_eq(@resize_handle.clamp_size(300.0, floor=360.0, max=200.0), 360.0)
  assert_eq(@resize_handle.clamp_size(10.0, floor=360.0, max=200.0), 360.0)
}

///|
test "clamp_px truncates fractional pixels toward zero" {
  assert_eq(@resize_handle.clamp_px(300.9, floor=100.0, max=500.0), 300)
  assert_eq(@resize_handle.clamp_px(99.9, floor=10.0, max=500.0), 99)
}
