///|
test "pre-selection suppression preserves focus and public mousedown" {
  let events : Array[String] = []
  run_mouse_down_selection_contract(
    true,
    true,
    () => {
      events.push("before-selection")
      true
    },
    () => events.push("focus"),
    () => events.push("dispatch-selection"),
    () => events.push("non-content"),
    () => events.push("emit-mousedown"),
  )
  assert_eq(events, ["before-selection", "focus", "emit-mousedown"])
}

///|
test "pre-selection fallthrough preserves ordinary selection dispatch" {
  let events : Array[String] = []
  run_mouse_down_selection_contract(
    true,
    true,
    () => {
      events.push("before-selection")
      false
    },
    () => events.push("focus"),
    () => events.push("dispatch-selection"),
    () => events.push("non-content"),
    () => events.push("emit-mousedown"),
  )
  assert_eq(events, [
    "before-selection", "focus", "dispatch-selection", "emit-mousedown",
  ])
}
