///|
/// The denial scan runs after the run's deadline has expired, so its work must
/// stay bounded however hard a snippet flooded: an over-budget log is scanned
/// at its head and tail only. With a tiny test budget, a denial in either
/// scanned region is found; one buried in the skipped middle is (by design)
/// not; a log within budget is scanned whole.
async test "denial scan is bounded to the log's head and tail" {
  @vfs.with_tmpdir(prefix="mbtx-denial-scan-", dir => {
    let denial = "sh: main.mbt: Operation not permitted\n"
    let filler_line = "\{String::make(63, 'x')}\n"
    fn filler(lines : Int32) -> String {
      let out = StringBuilder()
      for _ in 0..<lines {
        out.write_string(filler_line)
      }
      out.to_string()
    }

    async fn scan(name : String, content : String) -> Bool {
      let path = "\{dir}/\{name}.log"
      @fs.write_text(path, content, create_mode=CreateOrTruncate)
      log_shows_denial(
        path,
        text => text.contains("main.mbt: Operation not permitted"),
        budget_bytes=1024,
      )
    }

    // within budget (<= 2KB): scanned whole, wherever the denial sits
    assert_true(scan("small", filler(10) + denial + filler(10)))
    // over budget: the head region sees a leading denial
    assert_true(scan("head", denial + filler(64)))
    // over budget: the tail region sees a trailing denial
    assert_true(scan("tail", filler(64) + denial))
    // over budget with the denial only in the skipped middle: missed by design
    assert_false(scan("middle", filler(20) + denial + filler(20)))
    // no denial at all
    assert_false(scan("clean", filler(64)))
  })
}

///|
/// The build phase's artifact report is moon's own `{"artifacts_path":[…]}`
/// line: the tool takes the LAST well-formed one (a child moon invocation
/// cannot print into the build phase's dedicated log, so lines here are the
/// outer build's) and assumes no target-dir layout when it is present.
test "parse_artifacts_path reads moon's report line" {
  assert_true(
    parse_artifacts_path(
      "Downloading x@1.0\n{\"artifacts_path\":[\"/tmp/b/wasm/debug/build/single/single.wasm\"]}\n",
    )
    is Some("/tmp/b/wasm/debug/build/single/single.wasm"),
  )
  // The last report wins; malformed candidates are skipped, not fatal.
  let two = "{\"artifacts_path\":[\"/old\"]}\n{\"artifacts_path\":\"garbage\"\n{\"artifacts_path\":[\"/new\"]}"
  assert_true(parse_artifacts_path(two) is Some("/new"))
  assert_true(parse_artifacts_path("no report here\n") is None)
  assert_true(parse_artifacts_path("{\"artifacts_path\":[]}") is None)
}

///|
test "strip_artifact_report keeps only the human-facing build output" {
  let mixed = "Warning: [0002] unused\n{\"artifacts_path\":[\"/x\"]}\n"
  assert_eq(strip_artifact_report(mixed), "Warning: [0002] unused")
  assert_eq(strip_artifact_report("{\"artifacts_path\":[\"/x\"]}\n"), "")
}

///|
/// Build notes are bounded so the prepend cannot spend the margin between the
/// run's 48KB output cap and the agent loop's 60k tail-cutting clamp — the
/// margin that keeps the trailing stop/retry and sandbox guidance readable.
test "cap_build_notes bounds a warning flood and marks the cut" {
  assert_eq(cap_build_notes("short"), "short")
  let flood = String::make(20_000, 'w')
  let capped = cap_build_notes(flood)
  assert_true(capped.length() < 9_000)
  assert_true(capped.contains("build warnings truncated"))
}

///|
/// A run-phase failure or timeout must say that the build already succeeded.
test "finished_body and timeout_head identify run-phase failures" {
  assert_eq(finished_body("out\n", Some(0)), "out\n")
  let staged_failure = finished_body("trace", Some(3))
  assert_true(staged_failure.contains("run failed (exit 3) at RUNTIME"))
  assert_true(staged_failure.contains("from the run, not the build"))
  assert_true(
    finished_body("", Some(3)).contains(
      "the build succeeded, then the run failed (exit 3)",
    ),
  )
  // A signal is not an exit code: a crash must not read like a rejection.
  // The build reports name the exit the same way.
  assert_eq(exit_status(1), "exit 1")
  let crashed = if @async.platform is Windows {
    "exit -11"
  } else {
    "killed by signal 11"
  }
  assert_eq(exit_status(-11), crashed)
  assert_true(finished_body("", Some(-11)).contains("run failed (\{crashed})"))
  // A program mbtx stopped has no exit status; none is invented for it.
  assert_true(
    finished_body("head", None).contains(
      "run failed (stopped by mbtx before it exited)",
    ),
  )
  assert_true(timeout_head(5_000).contains("the PROGRAM that did not finish"))
  assert_eq(with_build_notes("", "body"), "body")
  assert_eq(with_build_notes("warn", "body"), "warn\nbody")
}

///|
/// The argument prefixes the spawn allowlist admits for `program`, in the
/// order `spawnable_commands` lists them.
fn spawn_prefixes(program : String) -> Array[Array[String]] {
  [
    for entry in spawnable_commands if entry.0 == program => entry.1
  ]
}

///|
/// Proton CLI is admitted one subcommand at a time. In particular, there is no
/// bare rule and no global working-directory prefix: callers set the child
/// process cwd instead of letting the command redirect itself elsewhere.
test "the spawn policy does not admit arbitrary Proton commands or global cwd options" {
  let proton_prefixes = spawn_prefixes("proton_cli")
  assert_false(proton_prefixes.contains([]))
  assert_false(proton_prefixes.contains(["-C"]))
  assert_false(proton_prefixes.contains(["--cwd"]))
}

///|
/// The prose that teaches the spawn allowlist is RENDERED from it, so a
/// command admitted to `spawnable_commands` reaches the model without a
/// second edit. This pins that: every program and every verb in the table has
/// to appear in the rendered list, which is the property the old hand-written
/// prose could not hold — `moon --version` and `moonx` had both drifted out
/// of a copy by the time it was replaced.
///
/// The wording around the list is deliberately not asserted; that only breaks
/// on rewrites.
test "the rendered spawn list covers every admitted command" {
  for (program, args_prefix) in spawnable_commands {
    let bullet = spawn_bullet(program)
    match args_prefix {
      // A program admitted with no prefix takes any arguments; there is no
      // verb to look for.
      [] => assert_true(bullet.contains("any arguments"))
      // Checked inside this program's OWN bullet and delimited, so a dropped
      // `moon add` cannot be covered by the `add` in `worktree list|add|prune`.
      [single] => assert_true(bullet_lists_verb(bullet, single))
      // Longer prefixes are grouped under their first token, so the whole
      // prefix is never one substring: check the group the parts land in.
      [head, .. rest] =>
        assert_true(
          bullet.contains("`\{head} ") && bullet.contains(rest.join("|")),
        )
    }
  }
}

///|
/// The rendered bullet for `program`, whitespace flattened so a wrap cannot
/// split a verb list, and with the following bullets cut off so a check reads
/// only this program's grant. Fails the test when the program has no bullet
/// at all, which is the coverage gap worth reporting by name.
fn spawn_bullet(program : String) -> String raise {
  let flattened = {
    let builder = StringBuilder()
    let mut in_space = false
    for char in spawn_list_markdown() {
      if char is (' ' | '\n') {
        if !in_space {
          builder.write_char(' ')
          in_space = true
        }
      } else {
        builder.write_char(char)
        in_space = false
      }
    }
    builder.to_string()
  }
  let opening = "- `\{program}` — "
  guard flattened.find(opening) is Some(start) else {
    fail("the rendered spawn list has no bullet for \{program}")
  }
  let body = flattened[start + opening.length():]
  match body.find(" - `") {
    Some(next) => body[:next].to_owned()
    None => body.to_owned()
  }
}

///|
/// Whether `bullet` offers `verb` as a whole entry of its comma-separated verb
/// list, rather than as a fragment of a longer word or of a grouped prefix.
/// Flags render as code, so both spellings count.
fn bullet_lists_verb(bullet : String, verb : String) -> Bool {
  let verbs = spawn_verbs(bullet)
  verbs.contains(verb) || verbs.contains("`\{verb}`")
}

///|
/// The single-token verbs a bullet lists, split back out of the rendered
/// prose. The verb list runs to whichever comes first: the `, plus ` that
/// introduces the grouped multi-token prefixes, or the `.` that ends the
/// sentence, even when no note follows — so neither a grouped prefix nor a
/// note's own commas can be mistaken for a verb.
fn spawn_verbs(bullet : String) -> Array[String] {
  let mut cut = bullet.length()
  for marker in [", plus ", "."] {
    if bullet.find(marker) is Some(index) && index < cut {
      cut = index
    }
  }
  // A bullet without a note ends at its closing period, not at `. `.
  let list = bullet[:cut]
  let list = if list is [.. head, '.'] { head } else { list }
  [
    for part in list.split(", ") => part.to_owned()
  ]
}

///|
/// Grouping is what lets one bullet describe several two-token prefixes, and
/// getting it wrong would silently narrow what the model believes it may run.
test "the rendered spawn list groups multi-token prefixes under one verb" {
  // Wrapping may break an entry across lines; the words are what matter.
  let rendered = spawn_list_markdown().replace_all(old="\n  ", new=" ")
  assert_true(rendered.contains("`worktree list|add|prune`"))
  assert_true(rendered.contains("`submodule update|status`"))
  assert_true(rendered.contains("`stash list|show`"))
  assert_true(rendered.contains("`publish --dry-run`"))
  // `git stash` with no verb is a push, and stays out along with `pop`.
  assert_false(rendered.contains("stash list|show|pop"))
}

///|
/// The description is the one place the model reads the list, so the render
/// has to actually reach it.
test "the mbtx description carries the rendered spawn list" {
  let text = description(
    background=true,
    escalation=false,
    delegation=false,
    auto_background_after_ms=5_000,
    foreground_timeout_ms=120_000,
    build_timeout_ms=20_000,
    workspace_writes=Allowed,
  )
  inspect(
    text,
    content=(
      #|Compile and run a self-contained MoonBit program and return its merged
      #|stdout/stderr and exit status.
      #|
      #|There are three ways to call the tool:
      #|- source + filename: save the source to that writable filename and run it.
      #|  Use both together when creating a script you want to inspect or run again.
      #|- source without filename: run a one-off inline program without saving it.
      #|- filename without source: run a script that already exists.
      #|
      #|For example, create and run a reusable script with
      #|`{"description":"Save and run a greeting","source":"---\nimport {\n  \"moonbitlang/core/env\",\n}\n---\n\nfn main {\n  println(@env.args()[1:])\n}\n","filename":"scripts/greet.mbtx"}`.
      #|Run it again with `{"description":"Run the saved greeting","filename":"scripts/greet.mbtx"}`.
      #|Missing parent directories are created. A saved script is never overwritten
      #|with different content; change it with the edit tool. Scripts compile to
      #|wasm and run under moonrun.
      #|
      #|For network lookups you expect to finish quickly, set a timeout to avoid
      #|waiting indefinitely. A good default is 10 seconds.
      #|
      #|## Which programs a snippet may start
      #|
      #|These, and nothing else:
      #|
      #|- `moon` — check, test, build, bench, run, fmt, add, remove, update, install,
      #|  tree, search, clean, new, ide, doc, explain, coverage, cram, package,
      #|  version, `--version`, `--help`, plus `publish --dry-run`. (Not plain
      #|  `publish`, `login` or `register`.)
      #|- `proton_cli` — `--version`, `--help`, new, dev, build, package, doctor, cef,
      #|  updater. Set `Cmd.cwd` for the project directory; the global `-C`/`--cwd`
      #|  options before the subcommand are refused.
      #|- `git` — `--version`, `--help`, status, log, diff, show, blame, describe,
      #|  rev-parse, rev-list, show-ref, for-each-ref, cat-file, check-ignore,
      #|  merge-base, range-diff, ls-files, ls-tree, ls-remote, shortlog, grep,
      #|  branch, tag, remote, reflog, add, commit, checkout, switch, restore, reset,
      #|  revert, rm, init, fetch, pull, push, rebase, cherry-pick, merge, plus `mv
      #|  --`, `submodule update|status`, `worktree list|add|prune`, `stash
      #|  list|show`. Not `config`. A global option BEFORE the subcommand (`-c`, `-C`,
      #|  `--git-dir`, `--work-tree`) is refused.
      #|- `gh` — pr, issue, run, api, plus `repo view|list`, `search
      #|  repos|code|issues|prs|commits`, `release list|view`, `workflow list|view`,
      #|  `auth status`.
      #|- `codex` — review. (A read-only review of the current branch/diff; not
      #|  `exec`, `install`, or a bare `codex`.)
      #|- `uname` — `-m`.
      #|- `diff` — any arguments. Structured comparison of two files.
      #|- `moonx` — any arguments. Runs other MoonBit binaries in wasm/sandbox mode.
      #|
      #|Anything else is REFUSED, including the obvious ones; if a refused command is
      #|genuinely what the task needs, say so rather than working around it.
      #|
      #|## Isolation and limits
      #|
      #|- A snippet runs with the workspace as its working directory, so RELATIVE paths
      #|  reach workspace files; pass `cwd` to run elsewhere. Its own build artifacts
      #|  stay in a temp dir — your `_build` is untouched.
      #|- A snippet's imports resolve against the REGISTRY, not your uncommitted edits.
      #|  To exercise working-tree code, add a `*_test.mbt` to that package and run
      #|  `moon test` as an admitted child process.
      #|- Direct filesystem IO READS anywhere and WRITES inside the workspace, its
      #|  own `@fs.tmpdir()`, and the configured session scratch directory shown in
      #|  Environment. Use the actual scratch path for cross-call files, binary
      #|  data, and command output. Temporary files must be consumed before the
      #|  execution ends. Prefer `edit`/`multi_edit`, `write`, and `remove` for
      #|  MoonBit source files, manifests, and deletions so changes stay
      #|  line-anchored, syntax-checked, and reviewable; commands such as `moon fmt`
      #|  and `git checkout` run normally. Writing outside these roots is refused by
      #|  policy — not a filesystem fault to debug or route around.
      #|- DNS and outbound connections are allowed. A snippet may bind/listen only on
      #|  IPv4 or IPv6 localhost; wildcard and external-interface binds are refused.
      #|  These network rules do not constrain an allowed child process.
      #|- Compiler warnings for the snippet are suppressed; pass `warning: "on"` to
      #|  see them.
      #|- For independent commands or probes, emit SEVERAL `mbtx` calls in the SAME
      #|  assistant turn — they run and come back together, saving a model round-trip
      #|  each.
      #|
      #|## Execution time
      #|
      #|The snippet is BUILT first, synchronously (up to
      #|20s): a failed build returns immediately, labeled `BUILD failed`, and the
      #|program never starts — so a failure labeled `at RUNTIME` really is from the
      #|run. Build time does not count against the run's own allowance below.
      #|
      #|Every call's RUN stays inline for up to 5s. If it is still running, it AUTOMATICALLY
      #|moves to a background job and returns the job id; no background flag or duration
      #|guess is needed. A wasm job is always the RUNNING PROGRAM — its build already
      #|succeeded, so the job's output and exit code are the program's own. A completion
      #|notice arrives when it finishes, so never wait with sleep loops or repeated
      #|polling: keep working and act on the notice. Read recent output with job_output
      #|and cancel it with job_stop. First do useful work on the user's request that
      #|is independent of the job, in parallel while it runs. Only when further
      #|progress depends on its results and no useful independent work remains,
      #|call job_wait with job_ids, alone in its tool batch. It pauses the turn until
      #|completion or user input, without a timeout. Explicitly finish when your
      #|work is complete.
    ),
  )
}

///|
/// The main agent's description: job runtime, approval channel, subagents
/// and a session scratch directory, so the escalation, delegation and
/// artifacts sections all appear. Pinned in full so a change to any of them
/// shows up as a reviewable diff.
test "the mbtx description for the main agent" {
  inspect(
    description(
      background=true,
      escalation=true,
      delegation=true,
      auto_background_after_ms=AutoBackgroundAfterMs,
      foreground_timeout_ms=ForegroundTimeoutMs,
      build_timeout_ms=BuildTimeoutMs,
      workspace_writes=Allowed,
      scratch_dir="/scratch",
    ),
    content=(
      #|Compile and run a self-contained MoonBit program and return its merged
      #|stdout/stderr and exit status.
      #|
      #|There are three ways to call the tool:
      #|- source + filename: save the source to that writable filename and run it.
      #|  Use both together when creating a script you want to inspect or run again.
      #|- source without filename: run a one-off inline program without saving it.
      #|- filename without source: run a script that already exists.
      #|
      #|For example, create and run a reusable script with
      #|`{"description":"Save and run a greeting","source":"---\nimport {\n  \"moonbitlang/core/env\",\n}\n---\n\nfn main {\n  println(@env.args()[1:])\n}\n","filename":"scripts/greet.mbtx"}`.
      #|Run it again with `{"description":"Run the saved greeting","filename":"scripts/greet.mbtx"}`.
      #|Missing parent directories are created. A saved script is never overwritten
      #|with different content; change it with the edit tool. Scripts compile to
      #|wasm and run under moonrun.
      #|
      #|For network lookups you expect to finish quickly, set a timeout to avoid
      #|waiting indefinitely. A good default is 10 seconds.
      #|
      #|## Which programs a snippet may start
      #|
      #|These, and nothing else:
      #|
      #|- `moon` — check, test, build, bench, run, fmt, add, remove, update, install,
      #|  tree, search, clean, new, ide, doc, explain, coverage, cram, package,
      #|  version, `--version`, `--help`, plus `publish --dry-run`. (Not plain
      #|  `publish`, `login` or `register`.)
      #|- `proton_cli` — `--version`, `--help`, new, dev, build, package, doctor, cef,
      #|  updater. Set `Cmd.cwd` for the project directory; the global `-C`/`--cwd`
      #|  options before the subcommand are refused.
      #|- `git` — `--version`, `--help`, status, log, diff, show, blame, describe,
      #|  rev-parse, rev-list, show-ref, for-each-ref, cat-file, check-ignore,
      #|  merge-base, range-diff, ls-files, ls-tree, ls-remote, shortlog, grep,
      #|  branch, tag, remote, reflog, add, commit, checkout, switch, restore, reset,
      #|  revert, rm, init, fetch, pull, push, rebase, cherry-pick, merge, plus `mv
      #|  --`, `submodule update|status`, `worktree list|add|prune`, `stash
      #|  list|show`. Not `config`. A global option BEFORE the subcommand (`-c`, `-C`,
      #|  `--git-dir`, `--work-tree`) is refused.
      #|- `gh` — pr, issue, run, api, plus `repo view|list`, `search
      #|  repos|code|issues|prs|commits`, `release list|view`, `workflow list|view`,
      #|  `auth status`.
      #|- `codex` — review. (A read-only review of the current branch/diff; not
      #|  `exec`, `install`, or a bare `codex`.)
      #|- `uname` — `-m`.
      #|- `diff` — any arguments. Structured comparison of two files.
      #|- `moonx` — any arguments. Runs other MoonBit binaries in wasm/sandbox mode.
      #|
      #|Anything else is REFUSED, including the obvious ones. When a refused command
      #|is genuinely what the task needs, two answers are legitimate: reach for the
      #|MoonBit replacement, or — when no replacement is faithful and the
      #|refused program IS the task — retry that one snippet with escalated=true and
      #|let the user decide. Reconstructing the refused command out of allowed parts
      #|without saying so is the answer that is not.
      #|
      #|## Isolation and limits
      #|
      #|- A snippet runs with the workspace as its working directory, so RELATIVE paths
      #|  reach workspace files; pass `cwd` to run elsewhere. Its own build artifacts
      #|  stay in a temp dir — your `_build` is untouched.
      #|- A snippet's imports resolve against the REGISTRY, not your uncommitted edits.
      #|  To exercise working-tree code, add a `*_test.mbt` to that package and run
      #|  `moon test` as an admitted child process.
      #|- Direct filesystem IO READS anywhere and WRITES inside the workspace, its
      #|  own `@fs.tmpdir()`, and the configured session scratch directory shown in
      #|  Environment. Use the actual scratch path for cross-call files, binary
      #|  data, and command output. Temporary files must be consumed before the
      #|  execution ends. Prefer `edit`/`multi_edit`, `write`, and `remove` for
      #|  MoonBit source files, manifests, and deletions so changes stay
      #|  line-anchored, syntax-checked, and reviewable; commands such as `moon fmt`
      #|  and `git checkout` run normally. Writing outside these roots is refused by
      #|  policy — not a filesystem fault to debug or route around.
      #|- DNS and outbound connections are allowed. A snippet may bind/listen only on
      #|  IPv4 or IPv6 localhost; wildcard and external-interface binds are refused.
      #|  These network rules do not constrain an allowed child process.
      #|- Compiler warnings for the snippet are suppressed; pass `warning: "on"` to
      #|  see them.
      #|- For independent commands or probes, emit SEVERAL `mbtx` calls in the SAME
      #|  assistant turn — they run and come back together, saving a model round-trip
      #|  each.
      #|
      #|## When the allowlist genuinely is not enough
      #|
      #|Set escalated=true to ask the user to run one snippet with NO policy: any
      #|program, and writes anywhere. The call then BLOCKS until a person answers, so
      #|it costs their attention — spend it only when the allowed programs cannot do
      #|the job, never as a first attempt or to skip reading a refusal. A refusal is
      #|final for the task; a withdrawn request decided nothing and ran nothing. Either way
      #|the snippet did not run, and the reply says which happened. The user sees this
      #|program and decides on it, so write it to be read: no extra reach beyond what
      #|the task needs, and the reason evident in the code itself.
      #|
      #|## Execution time
      #|
      #|The snippet is BUILT first, synchronously (up to
      #|20s): a failed build returns immediately, labeled `BUILD failed`, and the
      #|program never starts — so a failure labeled `at RUNTIME` really is from the
      #|run. Build time does not count against the run's own allowance below.
      #|
      #|Every call's RUN stays inline for up to 10s. If it is still running, it AUTOMATICALLY
      #|moves to a background job and returns the job id; no background flag or duration
      #|guess is needed. A wasm job is always the RUNNING PROGRAM — its build already
      #|succeeded, so the job's output and exit code are the program's own. A completion
      #|notice arrives when it finishes, so never wait with sleep loops or repeated
      #|polling: keep working and act on the notice. Read recent output with job_output
      #|and cancel it with job_stop. First do useful work on the user's request that
      #|is independent of the job, in parallel while it runs. Only when further
      #|progress depends on its results and no useful independent work remains,
      #|call job_wait with job_ids, alone in its tool batch. It pauses the turn until
      #|completion or user input, without a timeout. Explicitly finish when your
      #|work is complete.
      #|
      #|## Delegating to subagents
      #|
      #|A script starts child agents through the host, like any host tool:
      #|`@tools.call("subagent", {"kind": "explore", "input": {"query": ...}})`
      #|takes the same arguments as the `subagent` tool and returns `data.job_id`
      #|at once. `@tools.call("job_wait", {"job_ids": [...]})`
      #|returns within a minute with each child's state (drop ended ones and wait
      #|again); `job_output` gives a child's outcome and its report in chunks
      #|(`data.report.chunk`, read on from `offset` until `complete`); `job_stop`
      #|stops one. A script reaches only the children it started, and stopping the
      #|script stops them. Each child gets its own transcript and appears in the
      #|desktop.
      #|
      #|Bundled workflows that start subagents: `@builtin/review.mbtx` (below),
      #|`@builtin/change-review.mbtx` (reviews the working tree from three
      #|perspectives), `@builtin/repo-map.mbtx` (maps architecture, validation and
      #|extension points), `@builtin/simplify.mbtx` (sweeps MoonBit packages for
      #|safe simplifications and opens one pull request per package; `--no-pr`
      #|keeps them on local branches), `@builtin/shrink.mbtx` (shrinks the public
      #|API in rounds until `moon ide analyze` finds nothing left; one stacked pull
      #|request per round) and `@builtin/dream.mbtx` (consolidates
      #|high-signal lessons from session logs into `.openseek/memory/MEMORY.md`,
      #|`topics/*.md`, and reusable `.openseek/memory/skills/`; supports `--dry-run`
      #|and `--no-llm`).
      #|
      #|For an independent worktree review, run `@builtin/review.mbtx`, e.g. with args
      #|`["Check the CSV parser's CRLF and escaped-quote handling"]`.
      #|With empty args it audits the standing goal and its recorded baseline, which
      #|the engine supplies; args narrow that goal as an audit focus, or are the whole
      #|criteria when no goal stands. It prints the reviewer's full report (`findings`,
      #|`summary`, `stats`) and a `findings=N blockers=M` line, and FAILS on a blocker
      #|finding: the claim does not hold yet.
      #|
      #|File artifacts: write completed files under <session scratch>/artifact and reference scratch/artifact/FILENAME in an openseek-file fence. Add artifact to the fence info for an interactive HTML/SVG preview. Read the artifacts guide with @builtin/agent-guide.mbtx (args=["artifacts"], ptc=false).
    ),
  )
}

///|
/// A read-only child's description (explore, review): no job runtime, no
/// approval channel, workspace writes denied. Covers the foreground timeout
/// paragraph and the denied write rule the main agent never sees.
test "the mbtx description for a read-only child" {
  inspect(
    description(
      background=false,
      escalation=false,
      delegation=false,
      auto_background_after_ms=AutoBackgroundAfterMs,
      foreground_timeout_ms=ForegroundTimeoutMs,
      build_timeout_ms=BuildTimeoutMs,
      workspace_writes=Denied,
      scratch_dir="/scratch",
    ),
    content=(
      #|Compile and run a self-contained MoonBit program and return its merged
      #|stdout/stderr and exit status.
      #|
      #|There are three ways to call the tool:
      #|- source + filename: save the source to that writable filename and run it.
      #|  Use both together when creating a script you want to inspect or run again.
      #|- source without filename: run a one-off inline program without saving it.
      #|- filename without source: run a script that already exists.
      #|
      #|For example, create and run a reusable script with
      #|`{"description":"Save and run a greeting","source":"---\nimport {\n  \"moonbitlang/core/env\",\n}\n---\n\nfn main {\n  println(@env.args()[1:])\n}\n","filename":"scripts/greet.mbtx"}`.
      #|Run it again with `{"description":"Run the saved greeting","filename":"scripts/greet.mbtx"}`.
      #|Missing parent directories are created. A saved script is never overwritten
      #|with different content; change it with the edit tool. Scripts compile to
      #|wasm and run under moonrun.
      #|
      #|For network lookups you expect to finish quickly, set a timeout to avoid
      #|waiting indefinitely. A good default is 10 seconds.
      #|
      #|## Which programs a snippet may start
      #|
      #|These, and nothing else:
      #|
      #|- `moon` — check, test, build, bench, run, fmt, add, remove, update, install,
      #|  tree, search, clean, new, ide, doc, explain, coverage, cram, package,
      #|  version, `--version`, `--help`, plus `publish --dry-run`. (Not plain
      #|  `publish`, `login` or `register`.)
      #|- `proton_cli` — `--version`, `--help`, new, dev, build, package, doctor, cef,
      #|  updater. Set `Cmd.cwd` for the project directory; the global `-C`/`--cwd`
      #|  options before the subcommand are refused.
      #|- `git` — `--version`, `--help`, status, log, diff, show, blame, describe,
      #|  rev-parse, rev-list, show-ref, for-each-ref, cat-file, check-ignore,
      #|  merge-base, range-diff, ls-files, ls-tree, ls-remote, shortlog, grep,
      #|  branch, tag, remote, reflog, add, commit, checkout, switch, restore, reset,
      #|  revert, rm, init, fetch, pull, push, rebase, cherry-pick, merge, plus `mv
      #|  --`, `submodule update|status`, `worktree list|add|prune`, `stash
      #|  list|show`. Not `config`. A global option BEFORE the subcommand (`-c`, `-C`,
      #|  `--git-dir`, `--work-tree`) is refused.
      #|- `gh` — pr, issue, run, api, plus `repo view|list`, `search
      #|  repos|code|issues|prs|commits`, `release list|view`, `workflow list|view`,
      #|  `auth status`.
      #|- `codex` — review. (A read-only review of the current branch/diff; not
      #|  `exec`, `install`, or a bare `codex`.)
      #|- `uname` — `-m`.
      #|- `diff` — any arguments. Structured comparison of two files.
      #|- `moonx` — any arguments. Runs other MoonBit binaries in wasm/sandbox mode.
      #|
      #|Anything else is REFUSED, including the obvious ones; if a refused command is
      #|genuinely what the task needs, say so rather than working around it.
      #|
      #|## Isolation and limits
      #|
      #|- A snippet runs with the workspace as its working directory, so RELATIVE paths
      #|  reach workspace files; pass `cwd` to run elsewhere. Its own build artifacts
      #|  stay in a temp dir — your `_build` is untouched.
      #|- A snippet's imports resolve against the REGISTRY, not your uncommitted edits.
      #|  To exercise working-tree code, add a `*_test.mbt` to that package and run
      #|  `moon test` as an admitted child process.
      #|- Direct filesystem IO READS anywhere and WRITES only its own `@fs.tmpdir()`
      #|  and the configured session scratch directory shown in Environment. Use the
      #|  actual scratch path for cross-call files, binary data, and command output.
      #|  Temporary files must be consumed before the execution ends. Changing a
      #|  workspace file is the file tools' job, or a command's — `moon fmt`, `git
      #|  checkout` and friends are child processes and run normally. A write refusal
      #|  is that rule firing, not a filesystem fault to debug or route around.
      #|- DNS and outbound connections are allowed. A snippet may bind/listen only on
      #|  IPv4 or IPv6 localhost; wildcard and external-interface binds are refused.
      #|  These network rules do not constrain an allowed child process.
      #|- Compiler warnings for the snippet are suppressed; pass `warning: "on"` to
      #|  see them.
      #|- For independent commands or probes, emit SEVERAL `mbtx` calls in the SAME
      #|  assistant turn — they run and come back together, saving a model round-trip
      #|  each.
      #|
      #|## Execution time
      #|
      #|The snippet is BUILT first, synchronously (up to
      #|20s): a failed build returns immediately, labeled `BUILD failed`, and the
      #|program never starts — so a failure labeled `at RUNTIME` really is from the
      #|run. Build time does not count against the run's own allowance below.
      #|
      #|This context has no background-job runtime. A run may stay in the foreground
      #|for up to 300s; at that deadline it is cancelled and reported as a timeout.
      #|
      #|File artifacts: write completed files under <session scratch>/artifact and reference scratch/artifact/FILENAME in an openseek-file fence. Add artifact to the fence info for an interactive HTML/SVG preview. Read the artifacts guide with @builtin/agent-guide.mbtx (args=["artifacts"], ptc=false).
    ),
  )
}

///|
/// Codex CLI is admitted one verb only: the read-only `review`. There is no
/// bare rule and no verb that runs or installs an agent (`exec`, `install`),
/// so the prefix gating keeps the agentic binary's surface to review.
test "the spawn policy admits only the codex review verb" {
  let codex_prefixes = spawn_prefixes("codex")
  assert_eq(codex_prefixes.length(), 1)
  assert_eq(codex_prefixes[0], ["review"])
  assert_false(codex_prefixes.contains([]))
  assert_false(codex_prefixes.contains(["exec"]))
  assert_false(codex_prefixes.contains(["install"]))
}
