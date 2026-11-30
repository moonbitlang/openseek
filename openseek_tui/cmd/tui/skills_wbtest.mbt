///|
fn skills_test_state() -> State {
  State({
    api_key: "k",
    api_url: Some("https://proxy.example/v1/chat/completions"),
    model: Deepseek(V4Pro),
    cwd: ".",
    max_steps: Some(10),
    retry_attempts: None,
    retry_backoff_ms: None,
    thinking: Max,
    session_id: SessionId("skills-test"),
    session_root: ".openseek",
    system_prompt_file: None,
    system_prompt_addendum_file: None,
    engine: "openseek",
    engine_args_prefix: [],
    engine_version: Some(EngineModuleVersion),
  })
}

///|
fn skills_error_count(cmds : Array[Cmd]) -> Int32 {
  [ for cmd in cmds if cmd is AppendItem(Error(_)) => cmd ].length()
}

///|
test "/skills slash command lists skills and rejects arguments" {
  let state = skills_test_state()
  guard update(state, UiInput(SlashCommand(name="skills", arguments="")))
    is [ListSkills] else {
    fail("expected bare /skills to emit ListSkills")
  }
  for bad in ["sync", "enable moonbitlang-typst", "unknown"] {
    let cmds = update(
      state,
      UiInput(SlashCommand(name="skills", arguments=bad)),
    )
    assert_eq(skills_error_count(cmds), 1)
  }
}

///|
test "startup built-in sync stays quiet when unchanged or offline, and notifies after installs" {
  let state = skills_test_state()
  state.skills_syncing = true
  let err : @skill_library.BuiltinSkillError = {
    registry: { module_name: "moonbitlang/typst", package_path: "", },
    message: "offline",
  }
  assert_true(update(state, SkillsSynced(installed=0, errors=[err])).is_empty())
  assert_false(state.skills_syncing)
  assert_eq(state.builtin_skill_errors.length(), 1)
  assert_true(update(state, SkillsSynced(installed=0, errors=[])).is_empty())
  assert_true(state.builtin_skill_errors.is_empty())
  assert_true(
    update(state, SkillsSynced(installed=2, errors=[]))
    is [AppendItem(Input(Notice(_)))],
  )
}

///|
async test "format_skills_summary renders workspace, global, built-in, disabled, and errors" {
  let root = @fs.tmpdir(prefix="tui-skills-summary-")
  defer @fs.remove(root, recursive=true)
  let ws = "\{root}/ws"
  let lib = "\{root}/global"
  @fs.mkdir("\{ws}/.openseek/skills", recursive=true)
  @fs.write_text(
    "\{ws}/.openseek/skills/deploy.md",
    "---\nname: deploy\ndescription: Release workflow.\n---\nbody",
    create_mode=CreateOrTruncate,
  )
  @fs.mkdir("\{lib}/moonbitlang-typst", recursive=true)
  @fs.write_text(
    "\{lib}/moonbitlang-typst/SKILL.md",
    "---\nname: typst\ndescription: Typeset PDFs.\n---\nbody",
    create_mode=CreateOrTruncate,
  )
  @fs.write_text(
    "\{lib}/moonbitlang-typst/.mooncakes.json",
    "{\"kind\":\"standalone\",\"module\":\"moonbitlang/typst\",\"version\":\"1.0.0\",\"package\":\"\"}",
    create_mode=CreateOrTruncate,
  )
  @skill_library.set_skill_enabled(
    "moonbitlang-typst",
    enabled=false,
    library_dir=lib,
  )
  let summary = format_skills_summary(
    cwd=ws,
    library_dir=Some(lib),
    syncing=true,
    builtin_errors=[
      {
        registry: { module_name: "moonbitlang/office-cli", package_path: "", },
        message: "network unreachable",
      },
    ],
  )
  assert_true(summary.contains("Workspace skills"))
  assert_true(summary.contains("deploy — Release workflow."))
  assert_true(summary.contains("Global skills"))
  assert_true(summary.contains("typst [built-in, disabled] — Typeset PDFs."))
  assert_true(summary.contains("Built-in skills sync in progress…"))
  assert_true(summary.contains("moonbitlang/office-cli: network unreachable"))
}

///|
async test "format_skills_summary preserves workspace skills and sync errors when global library fails" {
  let root = @fs.tmpdir(prefix="tui-skills-readonly-")
  defer @fs.remove(root, recursive=true)
  let ws = "\{root}/ws"
  let broken_global = "\{root}/global"
  @fs.mkdir("\{ws}/.openseek/skills", recursive=true)
  @fs.write_text(
    "\{ws}/.openseek/skills/deploy.md",
    "---\nname: deploy\ndescription: Release workflow.\n---\nbody",
    create_mode=CreateOrTruncate,
  )
  // A regular file at `.lock` makes locking the global library fail, just like
  // a read-only global directory would.
  @fs.mkdir(broken_global, recursive=true)
  @fs.write_text(
    "\{broken_global}/.lock",
    "not a directory",
    create_mode=CreateOrTruncate,
  )
  let summary = format_skills_summary(
    cwd=ws,
    library_dir=Some(broken_global),
    syncing=false,
    builtin_errors=[
      {
        registry: { module_name: "moonbitlang/typst", package_path: "", },
        message: "cannot lock skills library",
      },
    ],
  )
  assert_true(summary.contains("Workspace skills"))
  assert_true(summary.contains("deploy — Release workflow."))
  assert_true(summary.contains("Global skills (\{broken_global}): unavailable"))
  assert_true(summary.contains("moonbitlang/typst: cannot lock skills library"))
}

///|
test "resolve_skills_dir matches platform-aware path semantics" {
  if @async.platform is Windows {
    assert_eq(
      resolve_skills_dir("C:\\work\\proj", "skills"),
      "C:\\work\\proj\\skills",
    )
    assert_eq(
      resolve_skills_dir("C:\\work\\proj", "D:\\abs\\skills"),
      "D:\\abs\\skills",
    )
  } else {
    assert_eq(resolve_skills_dir("/work/proj", "skills"), "/work/proj/skills")
    assert_eq(resolve_skills_dir("/work/proj", "/abs/skills"), "/abs/skills")
    assert_eq(
      resolve_skills_dir("/work/proj", "C:skills"),
      "/work/proj/C:skills",
    )
  }
}
