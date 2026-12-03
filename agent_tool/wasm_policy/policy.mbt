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
struct Policy {
  workspace_write : Bool
  guest_network : Bool
  commands : Array[(String, Array[String])]
  notes : Map[String, String]
}

///|
/// Construct a `Policy`. Defaults are fail-closed: workspace writes off, guest
/// network off, and no admitted child commands.
pub fn Policy::Policy(
  workspace_write~ : Bool = false,
  guest_network~ : Bool = false,
  commands~ : Array[(String, Array[String])] = [],
  notes~ : Map[String, String] = Map([]),
) -> Policy {
  { workspace_write, guest_network, commands, notes, }
}

///|
/// Whether the guest Wasm program may write inside the workspace root.
pub fn Policy::workspace_write(self : Policy) -> Bool {
  self.workspace_write
}

///|
/// Whether the guest Wasm program may use DNS, outbound TCP/UDP, and loopback
/// binds. Does not constrain allowed native child processes or host-side
/// `moon`/`moonx` preparation.
pub fn Policy::guest_network(self : Policy) -> Bool {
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
pub fn Policy::spawn_list_markdown(self : Policy) -> String {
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
pub fn Policy::to_document(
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
