///|
async test "desktop resource selection preserves missing tools and lazy export validation" {
  let root = @pathx.Path(@fs.tmpdir(prefix="host-resource-policy-"))
  defer @fs.remove(root.to_string(), recursive=true)
  let resources = desktop_resources({ dir: root, })
  assert_true(resources.moonbit is DesktopBundle)
  assert_eq(resources.skills, Some(root.join("seekmoon/skills").normalize()))
  assert_eq(resources.share, Some(root.join("seekmoon/share").normalize()))
  assert_eq(HostResources::from_path().skills, None)
  assert_eq(HostResources::from_path().share, None)
  let state = new_host_state("unused", resources~)
  try state.viz_assets() catch {
    _ => ()
  } noraise {
    _ => fail("missing export assets were accepted")
  }
}
