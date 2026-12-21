///|
test "session_root defaults to .openseek beside the workspace" {
  let parsed = @testkit.run_matches(argv=["write", "MoonBit"], env=Map([]))
  assert_eq(@setup.session_root(parsed), ".openseek")
}

///|
async test "complete system prompts load verbatim and saved sessions keep their prompt" {
  @vfs.with_tmpdir(prefix="openseek-prompt-", root => {
    let store = @store.SessionStore("\{root}/store")
    @fs.write_text(
      "\{root}/AGENTS.md",
      "project rule",
      create_mode=CreateOrTruncate,
    )
    let model : @deepseek.Model = Deepseek(V4Pro)
    let choices : Array[String?] = [
      None,
      Some(""),
      Some(
        @prompt.system_prompt_for_model(
          model,
          prompt=Custom("  Custom instructions\n中文\n"),
        ),
      ),
    ]
    for i, base in choices {
      if base is Some(text) {
        @fs.write_text("\{root}/custom.md", text, create_mode=CreateOrTruncate)
      }
      let parsed = @testkit.run_matches(
        argv=[
          ..base.map_or([], _ => ["--system-prompt-file", "custom.md"]),
          "--global-skills-dir",
          "\{root}/skills",
          "hello",
        ],
        env=Map([]),
      )
      let id = @agent_session.SessionId("prompt-\{i}")
      let session = @setup.load_or_new_session(
        store,
        id,
        parsed,
        model,
        workspace_root=root,
      )
      assert_true(
        session
        .system_prompt()
        .has_prefix(
          base.unwrap_or(@prompt.system_prompt_for_model(model)) +
          "\n\n## Environment",
        ),
      )
      assert_true(session.system_prompt().contains("project rule"))
      ignore(store.append(session, User(UserMessage(Content([Text("hello")])))))
      @fs.write_text(
        "\{root}/custom.md",
        "Changed instructions",
        create_mode=CreateOrTruncate,
      )
      let changed = @testkit.run_matches(
        argv=[
          "--system-prompt-file",
          "custom.md",
          "--global-skills-dir",
          "\{root}/skills",
          "hello",
        ],
        env=Map([]),
      )
      let resumed = @setup.load_or_new_session(
        store,
        id,
        changed,
        model,
        workspace_root=root,
      )
      assert_eq(resumed.system_prompt(), session.system_prompt())
    }
  })
}

///|
async test "one-shot runs record to a generated salted cli session by default" {
  let parsed = @testkit.run_matches(argv=["write", "MoonBit"], env={
    "DEEPSEEK": "test-key",
  })
  guard @setup.resolved_session_id(parsed) is Some(id) else {
    fail("expected a generated session id")
  }
  assert_true(id.value().has_prefix("cli-"))
  // cli- + YYYYMMDD-HHMMSS-mmm is 23 chars; anything beyond is the random
  // salt that keeps two same-millisecond launches under one session root
  // apart (mkdtemp-arbitrated, so its exact length is platform-defined).
  assert_true(id.value().length() > 24)
}

///|
async test "--no-session restores the ephemeral one-shot" {
  let parsed = @testkit.run_matches(argv=["--no-session", "write", "MoonBit"], env={
    "DEEPSEEK": "test-key",
  })
  assert_true(@setup.resolved_session_id(parsed) is None)
}

///|
async test "an explicit --session id is used verbatim" {
  let parsed = @testkit.run_matches(
    argv=["--session", "demo", "write", "MoonBit"],
    env={ "DEEPSEEK": "test-key" },
  )
  guard @setup.resolved_session_id(parsed) is Some(id) else {
    fail("expected the explicit id")
  }
  assert_eq(id.value(), "demo")
}

///|
async test "--session with --no-session is a contradiction" {
  let parsed = @testkit.run_matches(
    argv=["--session", "demo", "--no-session", "write", "MoonBit"],
    env={ "DEEPSEEK": "test-key" },
  )
  let _ = @setup.resolved_session_id(parsed) catch {
    error => {
      assert_true("\{error}".contains("--no-session contradicts --session"))
      return
    }
  }
  fail("expected a contradiction failure")
}

///|
async test "load_or_new_session defers first durable write until append" {
  @vfs.with_tmpdir(prefix="openseek-cli-session-", root => {
    let store = @store.SessionStore(root)
    let id : @agent_session.SessionId = SessionId("cli-test")
    let prompt_path = "\{root}/prompt.md"
    @fs.write_text(prompt_path, "system", create_mode=CreateOrTruncate)
    let parsed = @testkit.run_matches(
      argv=[
        "--session-root", root, "--session", "cli-test", "--system-prompt-file",
        prompt_path, "write", "MoonBit",
      ],
      // Pinned so the exact-prompt assertions stay machine-independent.
      env={
        "DEEPSEEK": "test-key",
        "OPENSEEK_GLOBAL_SKILLS_DIR": "\{root}/no-global-skills",
      },
    )
    let created = @setup.load_or_new_session(store, id, parsed, Deepseek(V4Pro))
    // The environment block is pinned by the environment-section tests above;
    // what this test owns is that the block reaches the stored prompt behind
    // the `--system-prompt-file` base.
    let grounded_prompt = @setup.configured_system_prompt(
      parsed,
      Deepseek(V4Pro),
      session_scratch_dir=store.scratch_dir(id),
    )
    assert_true(grounded_prompt.has_prefix("system\n\n## Environment"))
    assert_eq(created.system_prompt(), grounded_prompt)
    assert_eq(created.events().length(), 0)
    assert_false(store.exists(id))
    let with_event = store.append(
      created,
      User(UserMessage(Content([Text("hello")]))),
    )
    assert_eq(with_event.events().length(), 1)
    @fs.remove(prompt_path)
    let loaded = @setup.load_or_new_session(store, id, parsed, Deepseek(V4Pro))
    assert_eq(loaded.system_prompt(), grounded_prompt)
    assert_eq(loaded.events().length(), 1)
  })
}

///|
async test "new durable session header persists project layout" {
  @vfs.with_tmpdir(prefix="openseek-cli-session-layout-", root => {
    let workspace = "\{root}/workspace"
    @vfs.FileSystem::from_pairs([
      ("cmd/tool/main.mbt", "x"),
      ("toml/parser.mbt", "x"),
      (".openseek/ignored", "x"),
      ("_build/out/x", "x"),
    ]).write_to(workspace)
    @fs.write_text(
      "\{workspace}/prompt.md",
      "system",
      create_mode=CreateOrTruncate,
    )
    let real_workspace = @fs.realpath(workspace)
    let store = @store.SessionStore("\{real_workspace}/.openseek")
    let id : @agent_session.SessionId = SessionId("cli-test")
    let parsed = @testkit.run_matches(
      argv=[
        "--dir",
        workspace,
        "--session-root",
        ".openseek",
        "--session",
        id.value(),
        "--system-prompt-file",
        "prompt.md",
        "write",
        "MoonBit",
      ],
      env={
        "DEEPSEEK": "test-key",
        "OPENSEEK_GLOBAL_SKILLS_DIR": "\{workspace}/no-global-skills",
      },
    )
    let created = @setup.load_or_new_session(
      store,
      id,
      parsed,
      Deepseek(V4Pro),
      workspace_root=real_workspace,
    )
    let _ = store.append(created, User(UserMessage(Content([Text("hello")]))))
    let loaded = store.load(id)
    let prompt = loaded.system_prompt()
    assert_true(prompt.contains("Working directory: \{real_workspace}"))
    assert_true(prompt.contains("Project layout"))
    assert_true(prompt.contains("cmd/\n  tool/\ntoml/"))
    assert_false(prompt.contains(".openseek/ignored"))
    assert_false(prompt.contains("_build/"))
  })
}

///|
async test "new durable session stores AGENTS.md instructions" {
  @vfs.with_tmpdir(prefix="openseek-cli-session-agents-", root => {
    let workspace = "\{root}/workspace"
    @fs.mkdir(workspace, recursive=true)
    @fs.write_text(
      "\{workspace}/AGENTS.md",
      "workspace instructions",
      create_mode=CreateOrTruncate,
    )
    @fs.write_text(
      "\{workspace}/prompt.md",
      "system",
      create_mode=CreateOrTruncate,
    )
    let real_workspace = @fs.realpath(workspace)
    let store = @store.SessionStore("\{real_workspace}/.openseek")
    let id : @agent_session.SessionId = SessionId("cli-test")
    let parsed = @testkit.run_matches(
      argv=[
        "--dir",
        workspace,
        "--session-root",
        ".openseek",
        "--session",
        id.value(),
        "--system-prompt-file",
        "prompt.md",
        "write",
        "MoonBit",
      ],
      env={
        "DEEPSEEK": "test-key",
        "OPENSEEK_GLOBAL_SKILLS_DIR": "\{workspace}/no-global-skills",
      },
    )
    let created = @setup.load_or_new_session(
      store,
      id,
      parsed,
      Deepseek(V4Pro),
      workspace_root=real_workspace,
    )
    let _ = store.append(created, User(UserMessage(Content([Text("hello")]))))
    let loaded = store.load(id)
    assert_true(loaded.system_prompt().contains("workspace instructions"))
    @fs.remove("\{workspace}/AGENTS.md")
    let resumed = @setup.load_or_new_session(
      store,
      id,
      parsed,
      Deepseek(V4Pro),
      workspace_root=real_workspace,
    )
    assert_true(resumed.system_prompt().contains("workspace instructions"))
  })
}

///|
async test "load_or_new_session recovers empty interrupted session directory" {
  @vfs.with_tmpdir(prefix="openseek-cli-session-empty-dir-", root => {
    let id : @agent_session.SessionId = SessionId("cli-test")
    @fs.mkdir("\{root}/sessions/\{id.value()}", recursive=true)
    let prompt_path = "\{root}/prompt.md"
    @fs.write_text(prompt_path, "system", create_mode=CreateOrTruncate)
    let parsed = @testkit.run_matches(
      argv=[
        "--session-root",
        root,
        "--session",
        id.value(),
        "--system-prompt-file",
        prompt_path,
        "write",
        "MoonBit",
      ],
      // Pinned so the exact-prompt assertion stays machine-independent.
      env={
        "DEEPSEEK": "test-key",
        "OPENSEEK_GLOBAL_SKILLS_DIR": "\{root}/no-global-skills",
      },
    )
    let store = @store.SessionStore(root)
    let session = @setup.load_or_new_session(store, id, parsed, Deepseek(V4Pro))
    // The environment block is pinned by the environment-section tests above;
    // what this test owns is that the block reaches the stored prompt behind
    // the `--system-prompt-file` base.
    let grounded_prompt = @setup.configured_system_prompt(
      parsed,
      Deepseek(V4Pro),
      session_scratch_dir=store.scratch_dir(id),
    )
    assert_true(grounded_prompt.has_prefix("system\n\n## Environment"))
    assert_eq(session.system_prompt(), grounded_prompt)
    assert_eq(session.events().length(), 0)
    let with_event = store.append(
      session,
      User(UserMessage(Content([Text("hello")]))),
    )
    assert_eq(with_event.events().length(), 1)
  })
}

///|
async test "resuming an existing session preserves its prompt and stored file" {
  @vfs.with_tmpdir(root => {
    let store = @store.SessionStore(root)
    let id = @agent_session.SessionId("old-session")
    let old = @agent_session.Session(id, system_prompt="original custom prompt").append(
      User(UserMessage(Content([Text("keep history")]))),
    )
    store.create(old)
    let before = @fs.read_binary(store.session_file(id))
    let parsed = @testkit.run_matches(
      argv=["--system-prompt-file", "missing-prompt.md", "write", "MoonBit"],
      env={ "DEEPSEEK": "test-key" },
    )
    let resumed = @setup.load_or_new_session(store, id, parsed, Deepseek(V4Pro))
    assert_eq(resumed, old)
    assert_eq(@fs.read_binary(store.session_file(id)), before)
  })
}

///|
async test "load_or_new_session forwards resources policy to fresh sessions" {
  @vfs.with_tmpdir(prefix="openseek-session-resources-", root => {
    let share = "\{root}/share"
    @fs.mkdir("\{share}/skills/moonbitlang-typst", recursive=true)
    @fs.write_text(
      "\{share}/skills/moonbitlang-typst/SKILL.md",
      "---\nname: typst\ndescription: Typeset PDFs.\n---\n",
      create_mode=CreateOrTruncate,
    )
    let store = @store.SessionStore("\{root}/sessions")
    let parsed = @testkit.run_matches(argv=["write", "MoonBit"], env={
      "DEEPSEEK": "test-key",
      "OPENSEEK_GLOBAL_SKILLS_DIR": "\{root}/no-global-skills",
    })
    let disabled = @setup.load_or_new_session(
      store,
      SessionId("disabled-session"),
      parsed,
      Deepseek(V4Pro),
      workspace_root=root,
      resources=Disabled,
    )
    assert_false(disabled.system_prompt().contains("## Skills"))
    assert_false(disabled.system_prompt().contains("Bundled resources:"))
    let bundled = @setup.load_or_new_session(
      store,
      SessionId("bundled-session"),
      parsed,
      Deepseek(V4Pro),
      workspace_root=root,
      resources=Bundled(share),
    )
    assert_true(bundled.system_prompt().contains("## Skills"))
    assert_true(bundled.system_prompt().contains("typst — Typeset PDFs."))
  })
}

///|
test "artifacts_dir_override returns None when omitted, resolves relative paths, and rejects empty CLI value" {
  let omitted = @testkit.run_matches(argv=["write", "MoonBit"], env={
    "DEEPSEEK": "test-key",
  })
  assert_eq(
    @setup.artifacts_dir_override(omitted, workspace_root="/work"),
    None,
  )
  let explicit = @testkit.run_matches(
    argv=["--artifacts-dir", "out/artifacts", "write", "MoonBit"],
    env={ "DEEPSEEK": "test-key" },
  )
  assert_eq(
    @setup.artifacts_dir_override(explicit, workspace_root="/work"),
    Some("/work/out/artifacts"),
  )
  let empty = @testkit.run_matches(
    argv=["--artifacts-dir", "", "write", "MoonBit"],
    env={ "DEEPSEEK": "test-key" },
  )
  try
    ignore(@setup.artifacts_dir_override(empty, workspace_root="/work"))
  catch {
    err => assert_true("\{err}".contains("--artifacts-dir must not be empty"))
  } noraise {
    _ => fail("expected empty --artifacts-dir to be rejected")
  }
  let disabled = @testkit.run_matches(
    argv=["--no-artifacts", "write", "MoonBit"],
    env={ "DEEPSEEK": "test-key" },
  )
  assert_true(@setup.artifacts_disabled(disabled))
  assert_false(@setup.artifacts_disabled(omitted))
  let conflict = @testkit.run_matches(
    argv=[
      "--no-artifacts", "--artifacts-dir", "out/artifacts", "write", "MoonBit",
    ],
    env={ "DEEPSEEK": "test-key" },
  )
  try
    ignore(@setup.artifacts_dir_override(conflict, workspace_root="/work"))
  catch {
    err =>
      assert_true(
        "\{err}".contains("--no-artifacts contradicts --artifacts-dir"),
      )
  } noraise {
    _ => fail("expected --no-artifacts + --artifacts-dir conflict")
  }
}
