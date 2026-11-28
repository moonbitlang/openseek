///|
/// The default engine's pinned release must be the one this module compiles
/// against: the UI decodes that release's `serve` events and reads its session
/// files, so bumping the `moon.mod` import without the constant (or the reverse)
/// would pair the UI with an engine speaking a different protocol. The module's
/// own `version` moves in lockstep with it, so `openseek_tui@X` always runs
/// `openseek@X`. Moon runs tests from the module root, where `moon.mod` lives.
async test "EngineModuleVersion matches the moonbitlang/openseek import and the module version" {
  let manifest = @fs.read_text("moon.mod")
  let has_line = expected => {
    manifest.split("\n").any(line => line.trim() == expected)
  }
  assert_true(has_line("\"moonbitlang/openseek@\{EngineModuleVersion}\","))
  assert_true(has_line("version = \"\{TuiModuleVersion}\""))
}
