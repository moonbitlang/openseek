///|
/// Default `mbtx` sandbox policy before per-role specialization.
let default_wasm_policy : Policy = Policy(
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
    ("proton_cli", ["cef"]),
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
    // `clone`, and the plumbing (`fast-import`, `read-tree`, `update-index`,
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

///|
/// A role's sandbox policy for `mbtx` Wasm runs (`moonrun --policy`).
///
/// Roles construct a `Policy` declaring their workspace write access, guest
/// network permission, admitted child commands (each entry is
/// `(program, args_prefix)`, where an empty prefix admits any arguments), and
/// optional per-program model-facing notes rendered into the `mbtx` tool
/// description.
///
/// Runtime invariants (`tmp_dir`, `extra_roots`, `TMPDIR`) stay owned by
/// `to_document` so callers cannot accidentally drop or override them.
priv struct Policy {
  workspace_write : Bool
  guest_network : Bool
  commands : Array[(String, Array[String])]
  notes : Map[String, String]
}

///|
/// Construct a `Policy`. Defaults are fail-closed: workspace writes off, guest
/// network off, and no admitted child commands.
fn Policy::Policy(
  workspace_write~ : Bool = false,
  guest_network~ : Bool = false,
  commands~ : Array[(String, Array[String])] = [],
  notes~ : Map[String, String] = Map([]),
) -> Policy {
  { workspace_write, guest_network, commands, notes, }
}

///|
/// Whether the guest Wasm program may write inside the workspace root.
fn Policy::workspace_write(self : Policy) -> Bool {
  self.workspace_write
}

///|
/// Whether the guest Wasm program may use DNS, outbound TCP/UDP, and loopback
/// binds. Does not constrain allowed native child processes or host-side
/// `moon`/`moonx` preparation.
fn Policy::guest_network(self : Policy) -> Bool {
  self.guest_network
}

///|
/// Render this policy's admitted commands as the Markdown bullet list the model
/// reads in the `mbtx` tool description.
///
/// This function is why that description no longer restates the allowlist by
/// hand. The three renderings used to be maintained separately — the table
/// here, the tool description, and the system prompt — and a command admitted
/// to the table without both prose edits was a command the model never
/// learned it could use. Two entries had already drifted that way when this
/// was written: `moon --version`/`--help` (added to the table after a live
/// run burned three attempts on the refusal) and `moonx` (present in the
/// prompt, absent from the tool description).
///
/// One bullet per program, in first-appearance order. Single-token prefixes
/// render as a bare verb list; longer ones group under their first token
/// (`worktree list|add|prune`) after `plus`, since a multi-token prefix is a
/// narrower grant than the verb alone and reads as one; a program admitted
/// with an empty prefix renders as taking any arguments. Notes for programs
/// not present in `commands` are ignored.
fn Policy::spawn_list_markdown(self : Policy) -> String {
  // `Map` iterates in insertion order, which is the table's first-appearance
  // order.
  let by_program : Map[String, Array[Array[String]]] = Map([])
  for entry in self.commands {
    let (program, args_prefix) = entry
    by_program.get_or_init(program, () => []).push(args_prefix)
  }
  let bullets : Array[String] = []
  for program, prefixes in by_program {
    let singles : Array[String] = []
    // Multi-token prefixes, grouped under their shared first token in the
    // order the table lists them: `submodule update` and `submodule status`
    // become one `submodule update|status` entry rather than two bullets
    // repeating the verb.
    let tails : Map[String, Array[String]] = Map([])
    let mut any_arguments = false
    for args_prefix in prefixes {
      match args_prefix {
        [] => any_arguments = true
        // A bare verb reads as prose; a bare `--flag` does not, so flags are
        // set as code the way the surrounding text sets every other literal.
        [single] =>
          singles.push(
            if single.has_prefix("-") {
              "`\{single}`"
            } else {
              single
            },
          )
        [head, .. rest] =>
          tails.get_or_init(head, () => []).push(rest.join(" "))
      }
    }
    let parts : Array[String] = []
    if any_arguments {
      parts.push("any arguments")
    }
    if singles.length() > 0 {
      parts.push(singles.join(", "))
    }
    let grouped : Array[String] = []
    for head, rest in tails {
      grouped.push("`\{head} \{rest.join("|")}`")
    }
    if grouped.length() > 0 {
      parts.push("plus \{grouped.join(", ")}")
    }
    let note = match self.notes.get(program) {
      Some(text) if !text.is_empty() => " " + text
      _ => ""
    }
    bullets.push(wrap_bullet("- `\{program}` — \{parts.join(", ")}.\{note}"))
  }
  bullets.join("\n")
}

///|
/// Greedy-wrap one rendered bullet to the width the surrounding prose uses,
/// continuing lines with the two-space indent that keeps them inside the
/// bullet. Wrapping is cosmetic — the model reads either form — but an
/// unwrapped generated bullet beside hand-wrapped prose reads as a defect.
fn wrap_bullet(bullet : String) -> String {
  let width = 78
  let wrapped = StringBuilder()
  let mut column = 0
  for index, word in bullet.split(" ") {
    let word = word.to_owned()
    if index == 0 {
      wrapped.write_string(word)
      column = word.length()
      continue
    }
    // `column + 1 + word.length()` is where this word would end on the
    // current line; past the width it starts the next one instead.
    if column + 1 + word.length() > width {
      wrapped.write_string("\n  \{word}")
      column = 2 + word.length()
    } else {
      wrapped.write_string(" \{word}")
      column = column + 1 + word.length()
    }
  }
  wrapped.to_string()
}

///|
/// Build the `moonrun --policy` document for one snippet run.
///
/// Deny-by-default: moonrun denies every surface a policy does not name. Writes
/// name the roots a snippet has business in — its own temp directory, the lab
/// or session scratch, and, when `workspace` is given, that workspace — while
/// reads are open.
///
/// Reads are open because bounding them stops nothing this agent cannot already
/// do more easily, and costs steps to enforce. The read workflow accepts any
/// absolute path with no scope of its own, so any file on the machine is one
/// tool call away; `env.from_host` below hands the snippet every environment
/// variable the agent holds, API keys included. Against that, a read root list
/// buys no confidentiality — it only turns a wrong guess at where the toolchain
/// lives into a refusal that reads like a broken environment. Live runs spent
/// steps on exactly that, guessing `~/.moon`, `~/.mooncakes` and an opam-
/// installed `moon`, none of which the list happened to name.
///
/// Writes keep their bound for the reason reads do not: a snippet writing
/// outside the workspace and its scratch roots is INVISIBLE in the transcript,
/// where a `write` tool call naming the same path is right there to read.
/// Inside the workspace, the main agent is guided — not forced by policy — to
/// use `edit`/`multi_edit`, `write`, and `remove` for MoonBit source files and
/// deletions; read-only and worker roles omit `workspace` so they cannot write
/// the tree at all.
///
/// What this binds is the SNIPPET, on every platform. It does not reach the
/// child processes its `process` rules let the snippet start: those run with the
/// agent's own ambient access, and what bounds them is the allowlist itself —
/// which admits no shell, no interpreter, and no ad-hoc rewriter, and which
/// refuses git's reconfiguring global options because they precede the
/// subcommand.
/// `extra_env` names variables written into the GUEST environment on top of the
/// host's; `TMPDIR` is always overridden to `tmp_dir` last so the guest's
/// temporary directory stays confined to the run-owned write root.
fn Policy::to_document(
  self : Policy,
  tmp_dir~ : String,
  extra_roots~ : Array[String] = [],
  workspace? : String,
  extra_env~ : Map[String, String] = Map([]),
) -> Json {
  // Every plain root must be an EXISTING path: moonrun canonicalizes each one
  // when it loads the policy and fails the whole file otherwise. The temp
  // directory and lab are created before this runs; the workspace exists.
  let write_rules : Array[Json] = [
    Json(tmp_dir),
    ..extra_roots.map(Json::string),
    ..match workspace {
      Some(workspace) if self.workspace_write => [Json(workspace)]
      _ => []
    },
  ]
  let allow_rules : Array[Json] = [
    for entry in self.commands => {
      let (program, args_prefix) = entry
      if args_prefix.is_empty() {
        { "program": program }
      } else {
        { "program": program, "args_prefix": Json(args_prefix) }
      }
    }
  ]
  // When guest networking is enabled, snippets may resolve names and connect
  // out, but may listen only on the exact IPv4 and IPv6 loopback addresses.
  // moonrun requires IP literals in bind rules, so `localhost` itself is not a
  // valid spelling here.
  //
  // Like `fs`, these rules stop at the process boundary: an admitted child
  // retains the agent's ambient network access.
  let net : Json = if self.guest_network {
    { "dns": ["*"], "connect": ["*:*"], "bind": ["127.0.0.1:*", "[::1]:*"] }
  } else {
    { "dns": [], "connect": [], "bind": [] }
  }
  let env_set = extra_env.map((_, value) => Json(value))
  env_set["TMPDIR"] = Json(tmp_dir)
  {
    // A policy run BUILDS the guest environment rather than inheriting one, so
    // an empty list means an empty environment — `moon` could not even be
    // resolved by name. `"*"` copies the host's, which is what the shell tool
    // did and the only defensible choice here: a curated list would have to
    // know the variables the user's own project reads (`OPENAI_API_KEY`,
    // `DATABASE_URL`, whatever the tests need), and getting that wrong is
    // silent — the snippet, and the `moon test` it spawns, simply see nothing.
    // Confinement on this surface would be a functionality gate, not a boundary:
    // the agent process already holds these values.
    //
    // `TMPDIR` is then overridden, because under a policy moonrun resolves
    // `@fs.tmpdir()` from the POLICY's environment (`async_api/fs.rs::tmp_path`)
    // rather than the host's. Pointing it at a directory this run already owns
    // gives the snippet working scratch space without granting the host temp
    // directory, which would widen the read and write roots to hold every other
    // run's files. A native child ignores it either way — moonbitlang/async's
    // `stub.c` hardcodes `/tmp` off Windows — but a child is outside this
    // policy, so its temp directory is not this policy's business.
    "env": { "from_host": ["*"], "set": Json(env_set) },
    // `"*"` is moonrun's every-host-path wildcard — see the header for why
    // reads are open where writes are not.
    "fs": { "read": ["*"], "write": Json(write_rules) },
    "net": net,
    "process": { "allow": Json(allow_rules) },
  }
}

///|
test "default Policy is fail-closed in accessors, markdown, and to_document" {
  let policy = Policy()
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
  let policy = Policy(workspace_write=true, guest_network=true, commands=[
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
  let policy = Policy(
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
