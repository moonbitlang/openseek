///|
test "Target::readiness classifies ready, unresolved, and unavailable targets" {
  guard @resource.of_path(@interop.Local, "/scratch/maximize-test")
    is Some(scratch_root) else {
    fail("scratch resource fixture was invalid")
  }
  let target = @terminal.Target(
    channel=@interop.Local,
    session="maximize-test",
    placement=Some(@interop.Scratch(root=Some(scratch_root))),
    connected=true,
  )
  assert_eq(target.readiness(), @terminal.Ready)
  assert_true(target.has_workspace())
  assert_false(target.needs_workspace_directory())
  let unallocated = @terminal.Target(
    channel=@interop.Local,
    session="maximize-test",
    placement=Some(@interop.Scratch(root=None)),
    connected=true,
  )
  assert_eq(unallocated.readiness(), @terminal.Unavailable)
  assert_false(unallocated.has_workspace())
  assert_true(unallocated.needs_workspace_directory())
  let cloud = @terminal.Target::cloud(
    account="account",
    session="cloud-session",
    ready=true,
    epoch=1,
  )
  assert_eq(cloud.readiness(), @terminal.Ready)
  assert_true(cloud.has_workspace())
  assert_false(cloud.needs_workspace_directory())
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
      placement=Some(@interop.Scratch(root=Some(scratch_root))),
      connected=false,
    ).readiness(),
    @terminal.Unavailable,
  )
}
