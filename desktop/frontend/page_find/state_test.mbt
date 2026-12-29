///|
test "State::open_for seeds single-line selection, retains query across closes, and fences counts" {
  let closed = @page_find.State::closed()
  assert_false(closed.is_open())

  // Single-line seed populates query; multiline seed is ignored.
  let seeded = closed.open_for(
    @page_find.Transcript,
    "transcript:s1",
    seed="MoonBit",
  )
  assert_true(seeded.is_open())
  assert_eq(seeded.target(), @page_find.Transcript)
  assert_eq(seeded.scope(), "transcript:s1")
  assert_eq(seeded.query(), "MoonBit")

  let counted = seeded.counted(
    scope="transcript:s1",
    query="MoonBit",
    current=2,
    total=3,
  )
  assert_eq(counted.index(), 1)

  // Stale count from an earlier query or scope is ignored.
  assert_eq(
    counted.counted(scope="transcript:s2", query="MoonBit", current=1, total=9),
    counted,
  )
  assert_eq(
    counted.counted(scope="transcript:s1", query="other", current=1, total=9),
    counted,
  )

  // Multiline seed keeps the existing query and same-run state.
  let multiline = counted.open_for(
    @page_find.Transcript,
    "transcript:s1",
    seed="line1\nline2",
  )
  assert_eq(multiline, counted)

  // Dismissing closes Find while keeping the last query for a future reopen.
  let dismissed = counted.dismissed()
  assert_false(dismissed.is_open())
  assert_eq(dismissed.query(), "MoonBit")

  let reopened = dismissed.open_for(@page_find.Preview, "code:/work/a.mbt")
  assert_true(reopened.is_open())
  assert_eq(reopened.target(), @page_find.Preview)
  assert_eq(reopened.query(), "MoonBit")
  assert_eq(reopened.index(), 0)
}

///|
test "State::stepped wraps forward and backward across match counts" {
  let open = @page_find.State::closed()
    .open_for(@page_find.Preview, "code:/work/a.mbt")
    .with_query("fn")
    .counted(scope="code:/work/a.mbt", query="fn", current=1, total=3)

  // Backward from 1/3 wraps to index 2 (3/3).
  let wrapped_back = open.stepped(backward=true)
  assert_eq(wrapped_back.index(), 2)
  let at_last = wrapped_back.counted(
    scope="code:/work/a.mbt",
    query="fn",
    current=3,
    total=3,
  )

  // Forward from 3/3 wraps back to index 0 (1/3).
  let wrapped_fwd = at_last.stepped(backward=false)
  assert_eq(wrapped_fwd.index(), 0)

  // Stepping with zero matches stays at index 0.
  let empty = at_last.counted(
    scope="code:/work/a.mbt",
    query="fn",
    current=0,
    total=0,
  )
  assert_eq(empty.stepped(backward=false).index(), 0)
  assert_eq(empty.stepped(backward=true).index(), 0)
}
