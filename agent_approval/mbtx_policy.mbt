///|
/// The approval reviewer's `mbtx` sandbox policy: read-only, guest networking
/// disabled, no `moon` build/test/run commands ("no experiments"), only local
/// Git inspection, `diff`, and `moonx`.
///
/// Note: `guest_network=false` blocks guest Wasm networking; host-side `moonx`
/// package resolution may still need cache/network on a cold cache.
let mbtx_policy : @wasm_policy.Policy = Policy(
  workspace_write=false,
  guest_network=false,
  commands=[
    ("git", ["--version"]),
    ("git", ["--help"]),
    ("git", ["status"]),
    ("git", ["log"]),
    ("git", ["diff"]),
    ("git", ["show"]),
    ("git", ["blame"]),
    ("git", ["describe"]),
    ("git", ["rev-parse"]),
    ("git", ["rev-list"]),
    ("git", ["show-ref"]),
    ("git", ["for-each-ref"]),
    ("git", ["cat-file"]),
    ("git", ["check-ignore"]),
    ("git", ["merge-base"]),
    ("git", ["range-diff"]),
    ("git", ["ls-files"]),
    ("git", ["ls-tree"]),
    ("git", ["shortlog"]),
    ("git", ["grep"]),
    ("git", ["submodule", "status"]),
    ("git", ["worktree", "list"]),
    ("git", ["stash", "list"]),
    ("git", ["stash", "show"]),
    ("diff", []),
    ("moonx", []),
  ],
  notes={
    "git": "Not `config`. A global option BEFORE the subcommand (`-c`, `-C`, `--git-dir`, `--work-tree`) is refused.",
    "diff": "Structured comparison of two files.",
    "moonx": "Runs other MoonBit binaries in wasm/sandbox mode.",
  },
)
