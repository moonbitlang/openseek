///|
fn skills_test_state() -> State {
  State({
    provider: ApiKey,
    model_explicit: true,
    api_key: "k",
    api_url: Some("https://proxy.example/v1/chat/completions"),
    model: Deepseek(V4Pro),
    cwd: ".",
    max_steps: Some(10),
    max_context_continuations: None,
    compaction_limit: None,
    retry_attempts: None,
    retry_backoff_ms: None,
    thinking: Max,
    reasoning_effort: None,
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
  let share = "\{root}/share"
  @fs.mkdir("\{ws}/.openseek/skills/deploy", recursive=true)
  @fs.write_text(
    "\{ws}/.openseek/skills/deploy/SKILL.md",
    "---\nname: deploy\ndescription: Release workflow.\n---\nbody",
    create_mode=CreateOrTruncate,
  )
  @fs.mkdir("\{share}/skills/moonbitlang-typst", recursive=true)
  @fs.write_text(
    "\{share}/skills/moonbitlang-typst/SKILL.md",
    "---\nname: typst\ndescription: Typeset PDFs.\n---\nbody",
    create_mode=CreateOrTruncate,
  )
  @fs.write_text(
    "\{share}/skills/moonbitlang-typst/.mooncakes.json",
    "{\"kind\":\"standalone\",\"module\":\"moonbitlang/typst\",\"version\":\"0.1.11\"}",
    create_mode=CreateOrTruncate,
  )
  // Stale global copy at reserved slug yields to bundled built-in.
  @fs.mkdir("\{lib}/moonbitlang-typst", recursive=true)
  @fs.write_text(
    "\{lib}/moonbitlang-typst/SKILL.md",
    "---\nname: typst\ndescription: Stale copy.\n---\nold",
    create_mode=CreateOrTruncate,
  )
  @fs.mkdir("\{lib}/acme-notes", recursive=true)
  @fs.write_text(
    "\{lib}/acme-notes/SKILL.md",
    "---\nname: notes\ndescription: Local notes.\n---\nbody",
    create_mode=CreateOrTruncate,
  )
  @skill_library.SkillLibrary(root=lib).set_enabled("acme-notes", enabled=false)
  let summary = format_skills_summary(
    cwd=ws,
    library_dir=lib,
    resources=Bundled(share),
  )
  inspect(
    summary.replace_all(old=root, new="<root>"),
    content=(
      #|Workspace skills (<root>/ws/.openseek/skills):
      #|  - deploy — Release workflow.
      #|Global skills (<root>/global):
      #|  - notes [disabled] — Local notes.
      #|  - typst [built-in] — Typeset PDFs.
    ),
  )
  // Built-ins still render under the same section when library_dir is absent.
  let readonly_summary = format_skills_summary(
    cwd="\{root}/empty-ws",
    resources=Bundled(share),
  )
  inspect(
    readonly_summary,
    content=(
      #|Global skills:
      #|  - typst [built-in] — Typeset PDFs.
    ),
  )
}

///|
async test "format_skills_summary preserves workspace skills when global library fails" {
  let root = @fs.tmpdir(prefix="tui-skills-readonly-")
  defer @fs.remove(root, recursive=true)
  let ws = "\{root}/ws"
  let broken_global = "\{root}/global"
  @fs.mkdir("\{ws}/.openseek/skills/deploy", recursive=true)
  @fs.write_text(
    "\{ws}/.openseek/skills/deploy/SKILL.md",
    "---\nname: deploy\ndescription: Release workflow.\n---\nbody",
    create_mode=CreateOrTruncate,
  )
  // A directory at `.lock/lock` makes locking the global library fail,
  // exercising the same fallback as a read-only global directory.
  @fs.mkdir("\{broken_global}/.lock/lock", recursive=true)
  let summary = format_skills_summary(
    cwd=ws,
    library_dir=broken_global,
    resources=Disabled,
  )
  let normalized = summary.replace_all(old=root, new="<root>")
  assert_true(
    normalized.has_prefix(
      "Workspace skills (<root>/ws/.openseek/skills):\n  - deploy — Release workflow.\nGlobal skills (<root>/global): unavailable (",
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
