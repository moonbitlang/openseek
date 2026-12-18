///|
/// Default `mbtx` sandbox policy before per-role specialization.
let default_wasm_policy : @wasm_policy.Policy = Policy(
  workspace_write=true,
  guest_network=true,
  // The commands a snippet may spawn, as `moonrun --policy` process rules.
  //
  // This list is the agent's command vocabulary, not a security perimeter: the
  // programs on it can themselves run code (`moon run` compiles and runs a
  // program, `git` honours hooks), so what it buys is the LONG TAIL — an
  // arbitrary downloaded binary, `rm -rf /`, `curl | sh` — none of which a
  // legitimate turn needs.
  //
  // Nothing confines where the admitted programs then write: moonrun's `fs`
  // section binds the snippet and stops at the process boundary. What this list
  // can still say is which FORM of a command exists, and the git rules use it:
  // the options that would point git at another repository (`-C`, `--git-dir`,
  // `--work-tree`) precede the subcommand, so they match no prefix rule below.
  //
  // Entries are `(program, args_prefix)`. An empty prefix allows any arguments.
  // A prefix matches whole argument tokens from the front, so `moon` with
  // `["test"]` allows `moon test --filter x` but not `moon build`.
  //
  // This table is the only place the vocabulary is written. The prose the
  // model reads is rendered from it by `spawn_list_markdown` into the mbtx
  // tool description, and the system prompt points at that description rather
  // than restating it — so admitting a command is this edit and nothing else.
  // Add the caveats a prefix cannot express to `spawn_notes` below.
  commands=[
    // The MoonBit toolchain, which is most of what a turn runs. Listed per
    // subcommand rather than as a bare `moon` so the set is reviewable, and so
    // adding a new one is a deliberate edit.
    ("moon", ["check"]),
    ("moon", ["test"]),
    ("moon", ["build"]),
    // Benchmarks compile and run workspace code natively, exactly like `test`:
    // admitting one while refusing the other would guard nothing, and
    // performance work is a recurring task shape.
    ("moon", ["bench"]),
    // `moon run` is how a turn exercises a binary it just built: a freshly
    // compiled executable can never be on this list — its name did not exist
    // when the list was written — so without `moon run` the whole shape of task
    // "write a CLI, then probe its behaviour" is unreachable.
    //
    // It was briefly withheld on the grounds that it recovers an unconstrained
    // native process. That was not a real distinction: `moon test` compiles and
    // runs workspace code natively too, and no `fs` rule of this policy reaches
    // any child. The `target: "native"` refusal in `decode` keeps the SNIPPET
    // under policy; it was never a boundary around what the snippet may start.
    ("moon", ["run"]),
    ("moon", ["fmt"]),
    ("moon", ["add"]),
    ("moon", ["remove"]),
    ("moon", ["update"]),
    ("moon", ["install"]),
    ("moon", ["tree"]),
    // Registry keyword search: read-only, and the natural first step before
    // `moon add` when the module name is not known yet.
    ("moon", ["search"]),
    ("moon", ["clean"]),
    ("moon", ["new"]),
    ("moon", ["ide"]),
    ("moon", ["doc"]),
    ("moon", ["explain"]),
    ("moon", ["coverage"]),
    ("moon", ["cram"]),
    ("moon", ["package"]),
    // Packaging may be checked against the registry contract, but publishing a
    // release remains outside the snippet's command surface. Keeping
    // `--dry-run` in the prefix makes that distinction enforceable.
    ("moon", ["publish", "--dry-run"]),
    ("moon", ["version"]),
    // Asking what is installed is the first thing a turn does when something
    // looks wrong with the toolchain, and it is spelled with the FLAG far more
    // often than with the subcommand. Listing only `version` left `moon
    // --version` matching no rule: a live run spent three attempts on it —
    // plain, then with a rebuilt `PATH`, then by absolute path — reading each
    // refusal as a broken toolchain rather than as this list. `git --version` was
    // already here; the asymmetry was an oversight, not a decision.
    ("moon", ["--version"]),
    ("moon", ["--help"]),
    // Proton CLI is SeekMoon's supported desktop application workflow, but it
    // is still listed per subcommand so the surface remains reviewable. Callers
    // set `Cmd.cwd` instead of passing the global `-C`/`--cwd` option, whose
    // position before the subcommand deliberately matches no rule below.
    ("proton_cli", ["--version"]),
    ("proton_cli", ["--help"]),
    ("proton_cli", ["new"]),
    ("proton_cli", ["dev"]),
    ("proton_cli", ["build"]),
    ("proton_cli", ["package"]),
    ("proton_cli", ["doctor"]),
    ("proton_cli", ["setup"]),
    ("proton_cli", ["updater"]),
    // Version control, listed per subcommand for two reasons. The obvious one is
    // that whole dangerous subcommands can be left out. The second falls out of
    // how prefixes match: git's reconfiguring GLOBAL options come BEFORE the
    // subcommand, so `git -c core.pager=CMD status` has args starting with `-c`
    // and matches no rule here — which recovers, for free, the guard the shell
    // tool spent a parser on (`global_option_reconfigures`).
    //
    // What a prefix CANNOT do is gate flags: admitting `rebase` admits
    // `rebase --exec CMD`, since the flag follows the subcommand. Such a
    // subcommand is all-or-nothing, and the ones below are decided on whether the
    // long tail is worth losing the verb — not on whether the flag exists, since
    // `moon run` already runs arbitrary programs from this same list.
    ("git", ["--version"]),
    ("git", ["--help"]),
    ("git", ["status"]),
    ("git", ["log"]),
    ("git", ["diff"]),
    ("git", ["show"]),
    ("git", ["blame"]),
    ("git", ["describe"]),
    ("git", ["rev-parse"]),
    // Read-only queries, each a subset of something already here. They were
    // missing only because this list is written a subcommand at a time.
    ("git", ["rev-list"]),
    ("git", ["show-ref"]),
    ("git", ["for-each-ref"]),
    ("git", ["cat-file"]),
    ("git", ["check-ignore"]),
    ("git", ["merge-base"]),
    ("git", ["range-diff"]),
    ("git", ["ls-files"]),
    // `ls-files` reads the index, so listing a tree at another commit had no
    // spelling short of `cat-file -p` on a hash the turn must first resolve.
    ("git", ["ls-tree"]),
    ("git", ["ls-remote"]),
    ("git", ["shortlog"]),
    ("git", ["grep"]),
    ("git", ["branch"]),
    ("git", ["tag"]),
    ("git", ["remote"]),
    ("git", ["reflog"]),
    ("git", ["add"]),
    ("git", ["commit"]),
    ("git", ["checkout"]),
    ("git", ["switch"]),
    ("git", ["restore"]),
    ("git", ["reset"]),
    ("git", ["revert"]),
    ("git", ["rm"]),
    ("git", ["mv"]),
    ("git", ["init"]),
    ("git", ["clone"]),
    ("git", ["fetch"]),
    ("git", ["pull"]),
    ("git", ["push"]),
    // Once limited to --continue/--abort/--skip, to keep `--exec` out. That
    // guards nothing next to `moon run`, already here and running arbitrary
    // programs, and it refused a plain `git rebase origin/main` in a live turn.
    ("git", ["rebase"]),
    // Same reasoning as `rebase`: `-s`/`-X` can select a merge program, which
    // guards nothing next to `moon run`. A worker's change reaches the
    // launching checkout as a commit, and these are how it is taken:
    // `cherry-pick` for a linear history, `merge` when a merge commit is wanted.
    ("git", ["cherry-pick"]),
    ("git", ["merge"]),
    // Same shape: `submodule foreach` runs an arbitrary command, `worktree
    // move`/`remove --force` relocate or destroy files, and the stash stack is
    // SHARED by every worktree of a repository — a `pop` here can take an entry
    // another session pushed. Where the hazard sits in a verb rather than a flag,
    // a two-token prefix separates the reads from it exactly; `git stash` with no
    // verb is a push, so it stays out along with `pop`, `drop` and `clear`.
    ("git", ["submodule", "update"]),
    ("git", ["submodule", "status"]),
    ("git", ["worktree", "list"]),
    ("git", ["worktree", "add"]),
    // `prune` only garbage-collects the admin records of worktrees whose
    // DIRECTORY is already gone — it has no argument naming one to delete, so it
    // cannot reach a live tree the way `remove` can. That is what makes it the
    // safe half: delete your own worktree's directory, then prune the record.
    ("git", ["worktree", "prune"]),
    ("git", ["stash", "list"]),
    ("git", ["stash", "show"]),
    // Deliberately absent, matching the forms the shell tool pre-blocked:
    // `am`/`apply` (import arbitrary bytes), `clean` (permanently removes
    // untracked files), `bisect` (`run` executes a command),
    // and the plumbing (`fast-import`, `read-tree`, `update-index`,
    // `filter-branch`). In each of those the dangerous form is selected by a
    // FLAG, which follows the subcommand and so cannot be excluded by a prefix —
    // leaving the whole subcommand out is the only setting available.
    //
    // `difftool`/`mergetool` are out for a different reason: both drive an
    // interactive external program, which a headless turn cannot answer.
    //
    // `config` writes what LATER git commands do — `core.pager`, `alias.*`,
    // `protocol.ext.allow` (which makes `ls-remote 'ext::sh -c ...'` a process
    // launcher) — so it undoes the `git -c` refusal one command later.
    //
    // The forge CLI, likewise per subcommand: `gh extension` installs and then
    // runs third-party code, and `gh alias` turns any later invocation into
    // something else — both would make this list decorative.
    ("gh", ["pr"]),
    ("gh", ["issue"]),
    ("gh", ["run"]),
    ("gh", ["repo", "view"]),
    ("gh", ["repo", "list"]),
    ("gh", ["search", "repos"]),
    ("gh", ["search", "code"]),
    ("gh", ["search", "issues"]),
    ("gh", ["search", "prs"]),
    ("gh", ["search", "commits"]),
    ("gh", ["release", "list"]),
    ("gh", ["release", "view"]),
    ("gh", ["workflow", "list"]),
    ("gh", ["workflow", "view"]),
    ("gh", ["api"]),
    ("gh", ["auth", "status"]),
    // The Codex CLI, one verb only: `review` reads the current branch/diff and
    // reports findings — the review shape a shipping turn wants — while the
    // other verbs stay out: a bare `codex` opens an interactive agent, and
    // `exec`/`install` run or set one up. An admitted verb can still spawn
    // children of its own (the reviewer is an LLM agent, not a plain reader),
    // which is the already-accepted `moon run` shape; what the prefix buys is
    // that only the review FORM of this program exists in a turn's vocabulary.
    ("codex", ["review"]),
    // The only read-only utility without a MoonBit equivalent worth using:
    // `diff` produces a structured comparison. Its mutating counterparts (`rm`,
    // `mv`, `cp`, `chmod`) are absent because file changes belong to the file
    // tools and to `@fs`. Text search is `moonx cli/rg`, the MoonBit ripgrep
    // port, so native `rg` is not listed either.
    //
    // `cat`, `ls`, `head`, `tail`, `wc`, `sort`, `uniq`, `grep`, `printf`,
    // `echo`, `pwd`, `date` and `which` were dropped rather than listed.
    // Each is a line of MoonBit (`@fs`, string operations, `@env`) that works on
    // every platform, whereas the POSIX binaries do not exist on Windows — so
    // listing them offers the model a path that silently disappears there. It
    // would also cut against this tool's own advice, which is to capture
    // `out.stdout` and filter it in MoonBit instead of reaching for grep and awk.
    // Proton CLI probes the machine architecture with `uname -m`. This may be
    // unavailable on Windows.
    ("uname", ["-m"]),
    ("diff", []),
    // NOT listed: the general-purpose runners (`sh`, `bash`, `zsh`, `env`,
    // `xargs`, `python`, `node`, `perl`, `make`). Myshell exists so no shell sits
    // between the agent and a process; what the list buys is that going around
    // it takes intent.  
    // moonx inherits the sandbox policy from the agent, so it is not a security
    // perimeter.
    ("moonx", []),
  ],
  // The caveats about the spawn allowlist that no `args_prefix` can express:
  // which forms are deliberately absent, and which options are refused for
  // sitting before the subcommand where no prefix reaches them. Keyed by
  // program; a program named here renders its note after its verbs, and one
  // absent renders its verbs alone.
  //
  // Only the caveats live here. The verbs do NOT: `spawn_list_markdown`
  // derives those from `spawnable_commands` itself, so admitting a command is
  // one edit to one table and the prose that teaches it cannot fall behind.
  notes={
    "moon": "(Not plain `publish`, `login` or `register`.)",
    "proton_cli": "Set `Cmd.cwd` for the project directory; the global `-C`/`--cwd` options before the subcommand are refused.",
    "git": "Not `config`. A global option BEFORE the subcommand (`-c`, `-C`, `--git-dir`, `--work-tree`) is refused.",
    "codex": "(A read-only review of the current branch/diff; not `exec`, `install`, or a bare `codex`.)",
    "diff": "Structured comparison of two files.",
    "moonx": "Runs other MoonBit binaries in wasm/sandbox mode.",
  },
)
