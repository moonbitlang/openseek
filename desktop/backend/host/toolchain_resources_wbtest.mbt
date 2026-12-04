///|
async test "desktop resource selection preserves missing tools and lazy export validation" {
  let root = @pathx.Path(@fs.tmpdir(prefix="host-resource-policy-"))
  defer @fs.remove(root.to_string(), recursive=true)
  let resources = desktop_resources({ dir: root, packaged: true, })
  assert_true(resources.moonbit is DesktopBundle)
  assert_eq(resources.skills, Some(root.join("seekmoon/skills").normalize()))
  assert_eq(
    resources.builtin_skills,
    Some(root.join("seekmoon/builtin-skills").normalize()),
  )
  let unbundled = desktop_resources({ dir: root, packaged: false, })
  assert_eq(unbundled.skills, Some(root.join("skills").normalize()))
  assert_eq(unbundled.builtin_skills, None)
  assert_eq(HostResources::from_path().skills, None)
  assert_eq(HostResources::from_path().builtin_skills, None)
  let state = new_host_state("unused", resources~)
  try state.viz_assets() catch {
    _ => ()
  } noraise {
    _ => fail("missing export assets were accepted")
  }
}
