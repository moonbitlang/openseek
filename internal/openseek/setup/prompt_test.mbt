///|
/// Test helper: split a composed system prompt at the environment block so
/// the assertions below can target that block — or the cache-shared prefix
/// before it — without re-implementing its text.
fn split_composed_prompt(prompt : String) -> (String, String) raise {
  // `split_once` yields the text after the heading, so the heading is put
  // back: the returned block still starts where the snapshots expect it to.
  let heading = "## Environment"
  guard prompt.split_once(heading) is Some((prefix, body)) else {
    fail("composed prompt carries no environment block:\n\{prompt}")
  }
  (prefix.to_owned(), "\{heading}\{body}")
}

///|
async test "environment section names the cwd and appends the layout outline" {
  let parsed = @testkit.run_matches(argv=["write", "MoonBit"], env={
    "DEEPSEEK": "test-key",
    "OPENSEEK_GLOBAL_SKILLS_DIR": "no-global-skills",
  })
  let (_, section) = split_composed_prompt(
    @setup.configured_system_prompt(
      parsed,
      Deepseek(V4Flash),
      resources=Disabled,
    ),
  )
  let cwd = @fs.realpath(".")
  // Normalise the machine-specific CWD so the snapshot is portable across
  // local dev and CI, while still asserting a stable contiguous layout block.
  let portable = section.replace_all(old=cwd, new="{cwd}")
  // Sibling order follows the directory walk, so pin the header and the
  // nesting (indentation) rather than the order of `cmd/`'s children.
  for
    needle in [
      "Project layout (directories; hidden, build, and vendored dirs omitted):\n",
      "\ncmd/\n", "\n  openseek/\n", "\n  viz_app/\n    e2e/\n",
    ] {
    assert_true(
      portable.contains(needle),
      msg="missing \{needle.escape()} in layout outline:\n\{portable}",
    )
  }
}

///|
async test "environment section reports empty directory layout" {
  @vfs.with_tmpdir(root => {
    let parsed = @testkit.run_matches(argv=["write", "MoonBit"], env={
      "DEEPSEEK": "test-key",
      "OPENSEEK_GLOBAL_SKILLS_DIR": "\{root}/no-global-skills",
    })
    let (_, section) = split_composed_prompt(
      @setup.configured_system_prompt(
        parsed,
        Deepseek(V4Flash),
        workspace_root=root,
        resources=Disabled,
      ),
    )
    let resolved_root = @fs.realpath(root)
    let replaced = section.replace_all(old=resolved_root, new="{resolved_root}")
    inspect(
      replaced,
      content=(
        // language = markdown
        #|## Environment
        #|
        #|Working directory: {resolved_root}
        #|Relative paths resolve against it; treat it as the workspace root and stay inside it.
        #|Parent and sibling directories belong to other projects. Never pass a cwd you have not verified exists.
        #|Project layout (directories; hidden, build, and vendored dirs omitted):
        #|(empty directory): use `moon new` to create a new project here
      ),
    )
  })
}

///|
async test "environment section inline snapshot for deterministic layout" {
  @vfs.with_tmpdir(root => {
    @vfs.FileSystem({
      "a/one.txt": "x",
      "b/two.txt": "x",
      ".git/objects/o": "x",
      "node_modules/pkg/index.js": "x",
      "_build/out.log": "x",
    }).write_to(root)
    let resolved_root = @fs.realpath(root)
    let parsed = @testkit.run_matches(argv=["write", "MoonBit"], env={
      "DEEPSEEK": "test-key",
      "OPENSEEK_GLOBAL_SKILLS_DIR": "\{root}/no-global-skills",
    })
    let (_, section) = split_composed_prompt(
      @setup.configured_system_prompt(
        parsed,
        Deepseek(V4Flash),
        workspace_root=root,
        resources=Disabled,
      ),
    )
    inspect(
      section,
      content=(
        $|## Environment
        $|
        $|Working directory: \{resolved_root}
        $|Relative paths resolve against it; treat it as the workspace root and stay inside it.
        $|Parent and sibling directories belong to other projects. Never pass a cwd you have not verified exists.
        $|Project layout (directories; hidden, build, and vendored dirs omitted):
        $|a/
        $|b/
      ),
    )
  })
}

///|
async test "configured system prompt can replace and append files" {
  @vfs.with_tmpdir(prefix="openseek-prompt-config-", dir => {
    let prompt_path = "\{dir}/prompt.md"
    let addendum_path = "\{dir}/addendum.md"
    @fs.write_text(prompt_path, "base prompt\n", create_mode=CreateOrTruncate)
    @fs.write_text(addendum_path, "addendum\n", create_mode=CreateOrTruncate)
    let parsed = @testkit.run_matches(
      argv=[
        "--system-prompt-file", prompt_path, "--system-prompt-addendum-file", addendum_path,
        "write", "MoonBit",
      ],
      // The pinned global-skills dir keeps the exact-text assertion below
      // machine-independent: without it, a developer's ~/.openseek/skills
      // would append a ## Skills section (Codex review).
      env={
        "DEEPSEEK": "test-key",
        "OPENSEEK_GLOBAL_SKILLS_DIR": "\{dir}/no-global-skills",
      },
    )
    // Environment last: base and addendum form the cache-shared prefix; the
    // per-project cwd is the only divergence point.
    let (prefix, _) = split_composed_prompt(
      @setup.configured_system_prompt(
        parsed,
        Deepseek(V4Flash),
        resources=Disabled,
      ),
    )
    assert_eq(prefix, "base prompt\n\n\naddendum\n\n\n")
  })
}

///|
async test "configured system prompt advertises global skills" {
  @vfs.with_tmpdir(prefix="openseek-global-skills-", dir => {
    @fs.mkdir("\{dir}/skills/release", recursive=true)
    @fs.write_text(
      "\{dir}/skills/release/SKILL.md",
      // language = markdown
      (
        #|---
        #|name: release
        #|description: Cut a release.
        #|---
        #|steps
      ),
      create_mode=CreateOrTruncate,
    )
    let prompt_path = "\{dir}/prompt.md"
    @fs.write_text(prompt_path, "base\n", create_mode=CreateOrTruncate)
    let parsed = @testkit.run_matches(
      argv=["--system-prompt-file", prompt_path, "write", "MoonBit"],
      env={
        "DEEPSEEK": "test-key",
        "OPENSEEK_GLOBAL_SKILLS_DIR": "\{dir}/skills",
      },
    )
    let prompt = @setup.configured_system_prompt(
      parsed,
      Deepseek(V4Flash),
      resources=Disabled,
    )
    assert_true(prompt.contains("## Skills"))
    assert_true(
      prompt.contains(
        "release — Cut a release. (file: \{dir}/skills/release/SKILL.md)",
      ),
    )
  })
}

///|
async test "configured system prompt uses the selected workspace root" {
  @vfs.with_tmpdir(prefix="openseek-prompt-workspace-", workspace => {
    let real_workspace = @fs.realpath(workspace)
    @fs.write_text(
      "\{workspace}/prompt.md",
      "workspace prompt\n",
      create_mode=CreateOrTruncate,
    )
    @fs.mkdir("\{workspace}/.openseek/skills/release", recursive=true)
    @fs.write_text(
      "\{workspace}/.openseek/skills/release/SKILL.md",
      // language = markdown
      (
        #|---
        #|name: release
        #|description: Cut a workspace release.
        #|---
        #|steps
      ),
      create_mode=CreateOrTruncate,
    )
    let parsed = @testkit.run_matches(
      argv=[
        "--dir", workspace, "--system-prompt-file", "prompt.md", "write", "MoonBit",
      ],
      env={
        "DEEPSEEK": "test-key",
        "OPENSEEK_GLOBAL_SKILLS_DIR": "\{workspace}/no-global-skills",
      },
    )
    let prompt = @setup.configured_system_prompt(
      parsed,
      Deepseek(V4Flash),
      workspace_root=real_workspace,
      resources=Disabled,
    )
    assert_true(prompt.has_prefix("workspace prompt"))
    assert_true(prompt.contains("Working directory: \{real_workspace}"))
    assert_true(
      prompt.contains(
        "release — Cut a workspace release. (file: \{real_workspace}/.openseek/skills/release/SKILL.md)",
      ),
    )
  })
}

///|
async test "configured system prompt uses the selected built-in prompt" {
  let parsed = @testkit.run_matches(argv=["write", "MoonBit"], env={
    "DEEPSEEK": "test-key",
  })
  // Check prompt selection and composition, not the prompt's prose.
  let models : Array[@deepseek.Model] = [Deepseek(V4Flash), Deepseek(V4Pro)]
  for model in models {
    let (prefix, _) = split_composed_prompt(
      @setup.configured_system_prompt(parsed, model, resources=Disabled),
    )
    assert_eq(prefix, "\{@prompt.system_prompt_for_model(model)}\n\n")
  }
}

///|
async test "skills directories are advertised, shadowed by the user-level library" {
  @vfs.with_tmpdir(prefix="openseek-skills-dirs-", dir => {
    for skill in ["host/seekmoon", "host/release", "global/release"] {
      @fs.mkdir("\{dir}/\{skill}", recursive=true)
      @fs.write_text(
        "\{dir}/\{skill}/SKILL.md",
        "steps",
        create_mode=CreateOrTruncate,
      )
    }
    let parsed = @testkit.run_matches(
      argv=["--skills-dir", "\{dir}/host", "write", "MoonBit"],
      env={
        "DEEPSEEK": "test-key",
        "OPENSEEK_GLOBAL_SKILLS_DIR": "\{dir}/global",
      },
    )
    let skills = @setup.skill_library(
      parsed,
      workspace_root=dir,
      resources=Disabled,
    )
    assert_eq(skills.map(skill => skill.path()), [
      "\{dir}/global/release/SKILL.md",
      "\{dir}/host/seekmoon/SKILL.md",
    ])
  })
}

///|
async test "configured system prompt injects MEMORY.md after AGENTS.md and before Skills" {
  @vfs.with_tmpdir(prefix="openseek-memory-order-", root => {
    @fs.write_text(
      "\{root}/AGENTS.md",
      "repo rules",
      create_mode=CreateOrTruncate,
    )
    @fs.mkdir("\{root}/.openseek/memory", recursive=true)
    @fs.write_text(
      "\{root}/.openseek/memory/MEMORY.md",
      "- Prefer native tests first (topics/testing.md)",
      create_mode=CreateOrTruncate,
    )
    @fs.mkdir("\{root}/.openseek/skills/demo", recursive=true)
    @fs.write_text(
      "\{root}/.openseek/skills/demo/SKILL.md",
      "---\nname: demo\ndescription: Demo skill\n---\nsteps\n",
      create_mode=CreateOrTruncate,
    )
    let parsed = @testkit.run_matches(argv=["write", "MoonBit"], env={
      "DEEPSEEK": "test-key",
      "OPENSEEK_GLOBAL_SKILLS_DIR": "\{root}/no-global-skills",
    })
    let prompt = @setup.configured_system_prompt(
      parsed,
      Deepseek(V4Flash),
      workspace_root=root,
      resources=Disabled,
    )
    guard prompt.find("<project_instructions") is Some(agents_pos) else {
      fail("missing AGENTS.md section")
    }
    guard prompt.find("<project_memory") is Some(memory_pos) else {
      fail("missing MEMORY.md section")
    }
    guard prompt.find("## Skills") is Some(skills_pos) else {
      fail("missing Skills section")
    }
    assert_true(agents_pos < memory_pos && memory_pos < skills_pos)
  })
}

///|
async test "configured system prompt includes bundled resources when overridden" {
  @vfs.with_tmpdir(prefix="openseek-prompt-resources-", root => {
    let workspace = "\{root}/workspace"
    let share = "\{root}/share"
    @fs.mkdir(workspace, recursive=true)
    @fs.mkdir("\{share}/doc/moonbit", recursive=true)
    @fs.mkdir("\{share}/artifact/rabbita", recursive=true)
    @fs.mkdir("\{share}/skills/moonbitlang-typst", recursive=true)
    @fs.write_text(
      "\{share}/skills/moonbitlang-typst/SKILL.md",
      "---\nname: typst\ndescription: Typeset PDFs.\n---\nbundled\n",
      create_mode=CreateOrTruncate,
    )
    @fs.write_text("\{share}/.hash", "abc\n", create_mode=CreateOrTruncate)
    let parsed = @testkit.run_matches(argv=["write", "MoonBit"], env={
      "DEEPSEEK": "test-key",
      "OPENSEEK_GLOBAL_SKILLS_DIR": "\{root}/no-global-skills",
    })
    let prompt = @setup.configured_system_prompt(
      parsed,
      Deepseek(V4Flash),
      workspace_root=workspace,
      resources=Bundled(share),
    )
    let real_share = @fs.realpath(share)
    let real_skills = @fs.realpath("\{share}/skills")
    let real_workspace = @fs.realpath(workspace)
    let (_, section) = split_composed_prompt(prompt)
    let normalized = section
      .replace_all(old=real_skills, new="{share}/skills")
      .replace_all(old=real_share, new="{share}")
      .replace_all(old=real_workspace, new="{workspace}")
    inspect(
      normalized,
      content=(
        // language = markdown
        #|## Environment
        #|
        #|Working directory: {workspace}
        #|Relative paths resolve against it; treat it as the workspace root and stay inside it.
        #|Parent and sibling directories belong to other projects. Never pass a cwd you have not verified exists.
        #|Project layout (directories; hidden, build, and vendored dirs omitted):
        #|(empty directory): use `moon new` to create a new project here
        #|
        #|Bundled resources: {share}
        #|
        #|Directory layout relative to `Bundled resources`:
        #|
        #|```text
        #|.
        #|├── artifact
        #|│   └── rabbita
        #|└── doc
        #|    └── moonbit
        #|```
        #|
        #|## Skills
        #|
        #|Reusable skills are available. When a task matches one, read its file through mbtx (filename="@builtin/read.mbtx", args=[the file path]) BEFORE doing the work, then follow it. Listed skill files are pre-approved reads even when they sit outside the working directory.
        #|- typst — Typeset PDFs. (file: {share}/skills/moonbitlang-typst/SKILL.md)
      ),
    )
  })
}

///|
async test "bundled skills precedence skips reserved global slugs and allows workspace overrides" {
  @vfs.with_tmpdir(prefix="openseek-builtin-precedence-", root => {
    let share = "\{root}/share"
    let host_dir = "\{root}/host"
    let global_dir = "\{root}/home/.openseek/skills"
    let workspace = "\{root}/project"
    let real_skills = {
      @fs.mkdir("\{share}/skills/moonbitlang-typst", recursive=true)
      @fs.mkdir("\{share}/skills/moonbitlang-office-cli", recursive=true)
      @fs.mkdir("\{share}/skills/moonbit-community-proton", recursive=true)
      @fs.realpath("\{share}/skills")
    }
    @fs.write_text(
      "\{share}/skills/moonbitlang-typst/SKILL.md",
      "---\nname: typst\ndescription: Bundled typst.\n---\n",
      create_mode=CreateOrTruncate,
    )
    @fs.write_text(
      "\{share}/skills/moonbitlang-office-cli/SKILL.md",
      "---\nname: office-cli\ndescription: Bundled office.\n---\n",
      create_mode=CreateOrTruncate,
    )
    @fs.write_text(
      "\{share}/skills/moonbit-community-proton/SKILL.md",
      "---\nname: proton\ndescription: Bundled proton.\n---\n",
      create_mode=CreateOrTruncate,
    )
    @fs.mkdir("\{host_dir}/seekmoon", recursive=true)
    @fs.write_text(
      "\{host_dir}/seekmoon/SKILL.md",
      "---\nname: seekmoon\ndescription: Host tools.\n---\n",
      create_mode=CreateOrTruncate,
    )
    @fs.mkdir("\{global_dir}/moonbitlang-typst", recursive=true)
    @fs.write_text(
      "\{global_dir}/moonbitlang-typst/SKILL.md",
      "---\nname: typst\ndescription: Stale global copy.\n---\n",
      create_mode=CreateOrTruncate,
    )
    @fs.mkdir("\{global_dir}/custom-global", recursive=true)
    @fs.write_text(
      "\{global_dir}/custom-global/SKILL.md",
      "---\nname: custom-global\ndescription: User global skill.\n---\n",
      create_mode=CreateOrTruncate,
    )
    @fs.mkdir("\{workspace}/.openseek/skills/proton-override", recursive=true)
    @fs.write_text(
      "\{workspace}/.openseek/skills/proton-override/SKILL.md",
      "---\nname: proton\ndescription: Workspace proton.\n---\n",
      create_mode=CreateOrTruncate,
    )
    let parsed = @testkit.run_matches(
      argv=["--skills-dir", host_dir, "write", "MoonBit"],
      env={ "DEEPSEEK": "test-key", "OPENSEEK_GLOBAL_SKILLS_DIR": global_dir },
    )
    let skills = @setup.skill_library(
      parsed,
      workspace_root=workspace,
      resources=Bundled(share),
    )
    let workspace_skills = @path.Path(workspace)
      .join(Path(".openseek/skills"))
      .normalize()
      .to_string()
    assert_eq(skills.map(skill => (skill.name(), skill.path())), [
      ("typst", "\{real_skills}/moonbitlang-typst/SKILL.md"),
      ("proton", "\{workspace_skills}/proton-override/SKILL.md"),
      ("seekmoon", "\{host_dir}/seekmoon/SKILL.md"),
      ("office-cli", "\{real_skills}/moonbitlang-office-cli/SKILL.md"),
      ("custom-global", "\{global_dir}/custom-global/SKILL.md"),
    ])
  })
}
