///|
test "maximize is pure and preserves the size preference while hidden" {
  let emit : @cmd.Emit[@terminal.Msg] = @cmd.Emit(_ => @cmd.none)
  let input = @terminal.Input(
    ctx=@terminal.Ctx(
      channel=@interop.Local,
      session="maximize-test",
      placement=Some(@interop.Scratch(root=None)),
      dark_mode=false,
      connected=false,
    ),
    live_channels=[],
    has_devices=true,
  )
  let closed = @terminal.State::empty()
  let (_, unchanged, _) = closed.handle(
    emit,
    @terminal.Msg::toggle_maximized(),
    input,
  )
  assert_true(unchanged == closed)
  let (_, open, _) = closed.handle(emit, @terminal.Msg::toggle(), input)
  assert_true(open.is_open())
  assert_false(open.is_maximized())
  let (_, maximized, _) = open.handle(
    emit,
    @terminal.Msg::toggle_maximized(),
    input,
  )
  let (_, repeated, _) = open.handle(
    emit,
    @terminal.Msg::toggle_maximized(),
    input,
  )
  assert_true(maximized == repeated)
  assert_true(maximized.is_maximized())
  assert_false(open.is_maximized())
  let (_, hidden, _) = maximized.handle(emit, @terminal.Msg::toggle(), input)
  assert_false(hidden.is_open())
  assert_true(hidden.is_maximized())
  let (_, reopened, _) = hidden.handle(emit, @terminal.Msg::toggle(), input)
  assert_true(reopened == maximized)
  let (_, restored, _) = reopened.handle(
    emit,
    @terminal.Msg::toggle_maximized(),
    input,
  )
  assert_true(restored == open)
}
