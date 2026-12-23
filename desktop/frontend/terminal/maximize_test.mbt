///|
test "check_target classifies ready, unresolved, and unavailable contexts" {
  let ctx = @terminal.Ctx(
    channel=@interop.Local,
    session="maximize-test",
    placement=Some(@interop.Scratch(root=None)),
    connected=true,
  )
  assert_eq(@terminal.check_target(ctx), @terminal.Ready)
  assert_eq(
    @terminal.check_target(
      @terminal.Ctx(
        channel=@interop.Local,
        session="maximize-test",
        placement=None,
        connected=true,
      ),
    ),
    @terminal.Unresolved,
  )
  assert_eq(
    @terminal.check_target(
      @terminal.Ctx(
        channel=@interop.Local,
        session="maximize-test",
        placement=Some(@interop.Scratch(root=None)),
        connected=false,
      ),
    ),
    @terminal.Unavailable,
  )
}
