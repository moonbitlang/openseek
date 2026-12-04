///|
test "default Policy is fail-closed in accessors, markdown, and to_document" {
  let policy = @wasm_policy.Policy()
  assert_false(policy.workspace_write())
  assert_false(policy.guest_network())
  assert_eq(policy.spawn_list_markdown(), "")
  json_inspect(policy.to_document(tmp_dir="/run/tmp", workspace="/ws"), content={
    "env": { "from_host": ["*"], "set": { "TMPDIR": "/run/tmp" } },
    "fs": { "read": ["*"], "write": ["/run/tmp"] },
    "net": { "dns": [], "connect": [], "bind": [] },
    "process": { "allow": [] },
  })
}

///|
test "to_document merges extra_env while keeping TMPDIR bound to tmp_dir" {
  let policy = @wasm_policy.Policy(workspace_write=true, guest_network=true, commands=[
    ("moon", ["check", "--no-mbti"]),
    ("moonx", []),
  ])
  json_inspect(
    policy.to_document(
      tmp_dir="/run/tmp",
      extra_roots=["/lab"],
      workspace="/ws",
      extra_env={ "FOO": "bar", "TMPDIR": "/evil" },
    ),
    content={
      "env": {
        "from_host": ["*"],
        "set": { "FOO": "bar", "TMPDIR": "/run/tmp" },
      },
      "fs": { "read": ["*"], "write": ["/run/tmp", "/lab", "/ws"] },
      "net": {
        "dns": ["*"],
        "connect": ["*:*"],
        "bind": ["127.0.0.1:*", "[::1]:*"],
      },
      "process": {
        "allow": [
          { "program": "moon", "args_prefix": ["check", "--no-mbti"] },
          { "program": "moonx" },
        ],
      },
    },
  )
}

///|
test "spawn_list_markdown groups multi-token prefixes, renders unrestricted commands, and ignores notes for unlisted programs" {
  let policy = @wasm_policy.Policy(
    commands=[
      ("git", ["status"]),
      ("git", ["submodule", "status"]),
      ("git", ["worktree", "list"]),
      ("git", ["stash", "list"]),
      ("git", ["stash", "show"]),
      ("git", ["restore"]),
      ("git", ["checkout", "--"]),
      ("moonx", []),
    ],
    notes={
      "git": "Not `config`. A global option BEFORE the subcommand (`-c`, `-C`, `--git-dir`, `--work-tree`) is refused.",
      "moonx": "Runs other MoonBit binaries in wasm/sandbox mode.",
      "disabled": "must not appear",
    },
  )
  inspect(
    policy.spawn_list_markdown(),
    content=(
      #|- `git` — status, restore, plus `submodule status`, `worktree list`, `stash
      #|  list|show`, `checkout --`. Not `config`. A global option BEFORE the
      #|  subcommand (`-c`, `-C`, `--git-dir`, `--work-tree`) is refused.
      #|- `moonx` — any arguments. Runs other MoonBit binaries in wasm/sandbox mode.
    ),
  )
}
