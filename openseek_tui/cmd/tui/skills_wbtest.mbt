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
async test "format_skills_summary renders workspace, global, built-in, and disabled skills" {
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
    "{\"kind\":\"standalone\",\"module\":\"moonbitlang/typst\",\"version\":\"1.0.0\"}",
    create_mode=CreateOrTruncate,
  )
  @skill_library.set_skill_enabled(
    "moonbitlang-typst",
    enabled=false,
    library_dir=lib,
  )
  let summary = format_skills_summary(cwd=ws, library_dir=lib)
  inspect(
    summary.replace_all(old=root, new="<root>"),
    content=(
      #|Workspace skills (<root>/ws/.openseek/skills):
      #|  - deploy — Release workflow.
      #|Global skills (<root>/global):
      #|  - typst [built-in, disabled] — Typeset PDFs.
    ),
  )
}

///|
async test "format_skills_summary preserves workspace skills when global library fails" {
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
  // A directory at `.lock/lock` makes locking the global library fail with a
  // platform-independent message, exercising the same fallback as a read-only
  // global directory.
  @fs.mkdir("\{broken_global}/.lock/lock", recursive=true)
  let summary = format_skills_summary(cwd=ws, library_dir=broken_global)
  inspect(
    summary.replace_all(old=root, new="<root>"),
    content=(
      #|Workspace skills (<root>/ws/.openseek/skills):
      #|  - deploy — Release workflow.
      #|Global skills (<root>/global): unavailable (cannot lock skills library: <root>/global/.lock/lock is not a regular file; refusing to lock through it)
    ),
  )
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
