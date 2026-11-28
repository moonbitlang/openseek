///|
/// Keep `ModuleVersion` in step with `version` in the root `moon.mod`, so
/// `openseek --version` always reports the release built from this module.
async test "ModuleVersion matches the root moon.mod version" {
  let manifest = @fs.read_text("moon.mod")
  let expected = "version = \"\{ModuleVersion}\""
  assert_true(manifest.split("\n").any(line => line.trim() == expected))
}
