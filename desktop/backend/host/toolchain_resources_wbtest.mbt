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

///|
async test "bundled_builtin_skills finds sibling distribution directory and ignores unbundled binaries" {
  let root = @pathx.Path(@fs.tmpdir(prefix="host-bundled-skills-"))
  defer @fs.remove(root.to_string(), recursive=true)
  let bin = root.join("bin")
  let exe = bin.join("openseek-app-server")
  @fs.mkdir(bin.to_string(), recursive=true)
  @fs.write_text(exe.to_string(), "")
  assert_eq(bundled_builtin_skills(exe.to_string()), None)
  let skills = root.join("builtin-skills")
  @fs.mkdir(skills.to_string(), recursive=true)
  assert_eq(
    bundled_builtin_skills(exe.to_string()),
    Some(@pathx.Path(@fs.realpath(skills.to_string())).normalize()),
  )
}
