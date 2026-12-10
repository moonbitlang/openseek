///|
async test "skill content returns its error through a normal reply" {
  let reply = @skills.installed_content({ id: "../invalid", })
  assert_true(reply is SkillContentError("invalid skill id: ../invalid"))
  assert_eq(reply.to_json(), { "error": "invalid skill id: ../invalid" })
}

///|
async test "enablement returns library errors as typed replies" {
  let reply = @skills.set_enabled({ id: "../invalid", enabled: false, }, () => {
    ()
  })
  assert_true(reply is SkillEnabledError("invalid skill id: ../invalid"))
  assert_eq(reply.to_json(), { "error": "invalid skill id: ../invalid" })
}

///|
async test "bundled built-ins list, preview, and refuse mutations with empty builtin_errors" {
  let root = @fs.tmpdir(prefix="desktop-skills-ops-")
  defer @fs.remove(root, recursive=true)
  let builtins = "\{root}/share/skills"
  let user = "\{root}/missing-user-skills"
  @fs.mkdir("\{builtins}/moonbitlang-typst", recursive=true)
  @fs.write_text(
    "\{builtins}/moonbitlang-typst/SKILL.md",
    "---\nname: typst\ndescription: Typeset PDFs.\n---\nBundled body\n",
    create_mode=CreateOrTruncate,
  )
  @fs.write_text(
    "\{builtins}/moonbitlang-typst/.mooncakes.json",
    "{\"kind\":\"standalone\",\"module\":\"moonbitlang/typst\",\"version\":\"0.1.11\"}",
    create_mode=CreateOrTruncate,
  )
  guard @skills.installed(library_dir=user, builtin_dir=builtins)
    is InstalledSkills([skill], builtin_errors=[]) else {
    fail("expected one built-in skill with empty builtin_errors")
  }
  assert_eq(skill.id, "moonbitlang-typst")
  assert_eq(skill.source, "moonbitlang/typst@0.1.11")
  assert_true(skill.builtin && skill.enabled)
  guard @skills.installed_content(
      { id: "moonbitlang-typst", },
      library_dir=user,
      builtin_dir=builtins,
    )
    is SkillContent(body) else {
    fail("expected built-in skill content")
  }
  assert_true(body.contains("Bundled body"))
  assert_true(
    @skills.set_enabled(
      { id: "moonbitlang-typst", enabled: false, },
      () => (),
      library_dir=user,
      builtin_dir=builtins,
    )
    is SkillEnabledError(_),
  )
  assert_true(
    @skills.uninstall(
      { id: "moonbitlang-typst", },
      () => (),
      library_dir=user,
      builtin_dir=builtins,
    )
    is SkillUninstallError(_),
  )
  assert_true(
    @skills.install(
      { module_name: "moonbitlang/typst", version: "0.1.12", },
      () => (),
      library_dir=user,
      builtin_dir=builtins,
    )
    is SkillInstallError(_),
  )
}
