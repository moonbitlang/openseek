///|
test "Target::readiness classifies ready, unresolved, and unavailable targets" {
  let target = @terminal.Target(
    channel=@interop.Local,
    session="maximize-test",
    placement=Some(@interop.Scratch(store=None, root=None)),
    connected=true,
  )
  assert_eq(target.readiness(), @terminal.Ready)
  assert_eq(
    @terminal.Target(
      channel=@interop.Local,
      session="maximize-test",
      placement=None,
      connected=true,
    ).readiness(),
    @terminal.Unresolved,
  )
  assert_eq(
    @terminal.Target(
      channel=@interop.Local,
      session="maximize-test",
      placement=Some(@interop.Scratch(store=None, root=None)),
      connected=false,
    ).readiness(),
    @terminal.Unavailable,
  )
}
