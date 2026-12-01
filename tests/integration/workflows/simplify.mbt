///|
/// The simplify sweep's scripted children. Scouts cite candidates, some of
/// which the script must drop; each package's worker ends a different way;
/// reviewers accept, reject or hedge.
fn FakeHost::simplify_child(
  self : FakeHost,
  job : String,
  arguments : Json,
) -> Result[Json, String] raise {
  guard arguments
    is { "kind": String(kind), "label": String(label), "input": input, .. } else {
    fail("unexpected start: \{arguments.stringify()}")
  }
  let cite = (file : String, line : Int32, note : String) => {
    ({ "file": file, "line": line, "note": note } : Json)
  }
  match kind {
    "explore" if label.has_prefix("simplify:scout-") => {
      assert_true(arguments is { "max_steps": 80, .. }, msg=label)
      guard input is { "query": String(query), "hints": String(hints), .. } else {
        fail("scout input: \{input.stringify()}")
      }
      assert_true(hints.contains("# Simplifying MoonBit safely"), msg=hints)
      assert_true(
        query.contains("git show \{self.fixture["head"]}:<file>"),
        msg=query,
      )
      if self.mode == "simplify-publish" {
        assert_true(
          query.contains("pattern matching") && !query.contains("--pr"),
          msg=query,
        )
      }
      // Every scout cites everything; the script keeps a citation only from
      // the scout whose packages own its file.
      if self.mode
        is ("simplify-parallel" | "simplify-contended" | "simplify-transient") {
        return Ok({
          "answer": "one candidate per queued package",
          "citations": [
            for index in 1..<=16 => cite("queue/p\{index}/q.mbt", 1, "slice")
          ],
        })
      }
      Ok({
        "answer": "candidates by package",
        "citations": [
          cite("alpha/a.mbt", 1, "pattern: bind the parts"),
          cite("alpha/a.mbt", 1, "pattern: bind the parts"),
          cite("./alpha/b.mbt", 2, "range loop: for i in 0..<n"),
          cite("alpha/generated_x.mbt", 1, "generated"),
          cite("alpha/nested/n.mbt", 1, "comprehension"),
          cite("beta/b.mbt", 1, "interpolation"),
          cite("delta/d.mbt", 1, "slice"),
          cite("gamma/g.mbt", 1, "inline the helper"),
          cite("missing.mbt", 1, "not a file"),
          { "file": "README.md" },
        ],
      })
    }
    "explore" => {
      assert_true(label.has_prefix("simplify:review-"), msg=label)
      assert_true(arguments is { "max_steps": 60, .. }, msg=label)
      guard input is { "query": String(query), .. } &&
        query
        .split("\n")
        .filter_map(line => line.strip_prefix("Package: "))
        .head()
        is Some(dir) else {
        fail("review input: \{input.stringify()}")
      }
      let dir = dir.to_owned()
      assert_true(
        query.contains("Commit: \{self.fixture[dir]}") &&
        query.contains("Base: \{self.fixture["head"]}"),
        msg=query,
      )
      match dir {
        "alpha" if self.mode == "simplify-review-recovered" &&
          !self.fixture.contains("failed-once") => {
          self.fixture["failed-once"] = "yes"
          Err("finished without a report")
        }
        "alpha" if self.mode == "simplify-review-missing" =>
          Err("failed: step limit")
        "alpha" =>
          Ok({
            "answer": if self.mode == "simplify-limit" {
              "VERDICT: ACCEPT probably\nlooks fine"
            } else {
              "VERDICT: ACCEPT.\nbehavior unchanged\nboth rewrites keep the order\nValidation: subprocess test denied on both base and head\nPackage check passed."
            },
            "unresolved": "could not verify subprocess behavior",
            "citations": [],
          })
        "beta" =>
          Ok({
            "answer": "VERDICT: REJECT\nloosens an invariant",
            "citations": [cite("beta/b.mbt", 1, "adds mut")],
          })
        _ => Err("unexpected review of \{dir}")
      }
    }
    "worker" => {
      guard label.strip_prefix("simplify:") is Some(dir) &&
        arguments
        is {
          "worktree": {
            "name": String(name),
            "base": String(worker_base),
            "allowed_paths": Array(paths),
            ..
          },
          ..
        } &&
        input is { "task": String(task), "context": String(context), .. } else {
        fail("worker start: \{arguments.stringify()}")
      }
      let dir = dir.to_owned()
      assert_true(
        name.length() <= 40 &&
        name.has_prefix("simp-") &&
        name
        .iter()
        .all(char => {
          (char >= 'a' && char <= 'z') ||
          (char >= '0' && char <= '9') ||
          char == '-'
        }),
        msg=name,
      )
      assert_true(context.contains("# Simplifying MoonBit safely"))
      assert_eq(worker_base, self.fixture["head"])
      assert_true(task.contains("AGENTS.md"), msg=task)
      // Only the package's own source: no generated file, no nested package.
      if dir == "alpha" {
        assert_eq(Json::array(paths), ["alpha/a.mbt", "alpha/b.mbt"])
      }
      if self.mode is ("simplify-incomplete" | "simplify-interrupted") {
        return Err("failed: step limit")
      }
      let head = self.fixture["head"]
      let (state, base) : (Json, String) = match dir {
        "delta" if self.mode == "simplify-unmergeable" =>
          (
            {
              "kind": "unmergeable",
              "defects": ["changed delta/moon.pkg outside the allowed paths"],
            },
            head,
          )
        "delta" => ({ "kind": "no_changes" }, head)
        _ if dir.has_prefix("queue/") => ({ "kind": "no_changes" }, head)
        // HEAD moved under this worker: its base is another commit.
        "gamma" =>
          (
            { "kind": "committed", "commit": self.fixture["gamma"] },
            self.fixture["beta"],
          )
        _ => ({ "kind": "committed", "commit": self.fixture[dir] }, head)
      }
      let workspace = (state : Json) => {
        (
          {
            "kind": "worktree",
            "worktree": {
              "name": name,
              "path": "/tmp/\{name}",
              "branch": self.fixture
              .get("branch:\{dir}")
              .unwrap_or("openseek/\{name}--1a2b3c4d-sr-1"),
              "base": base,
              "allowed_paths": Json::array(paths),
              "state": state,
            },
          } : Json)
      }
      self.workspaces[job] = workspace(state)
      // Beta holds its slot through a simulated slow capture.
      if dir == "beta" {
        self.workspaces[job] = workspace({ "kind": "working" })
        self.fixture["capture:\{job}"] = workspace(state).stringify()
      }
      Ok({
        "schema_version": 1,
        "status": if dir == "alpha/nested" {
          "partial"
        } else {
          "done"
        },
        "summary": "simplified \{dir}",
        "verification": if dir == "alpha" {
          "moon check: pass; moon test: pass\nValidation: package checks passed on retry"
        } else if dir == "alpha/nested" {
          "moon test blocked by missing executable"
        } else {
          "moon check: pass; moon test: pass"
        },
        "post_edit_check_timeouts": if dir == "alpha" {
          2
        } else {
          null
        },
      })
    }
    _ => fail("unexpected start: \{arguments.stringify()}")
  }
}

///|
/// The stub `gh` the sweep calls: it records each call and answers the three
/// it makes.
async fn gh_child(dir : String) -> Unit {
  let args = @env.args()
  append(
    dir + "/gh.jsonl",
    Json::array([ for arg in args[1:] => Json::string(arg) ]).stringify(),
  )
  match args {
    [_, "repo", "view", ..] => println("example/repo")
    [_, "auth", "status", ..] => ()
    [_, "pr", "list", ..] => println(@fs.read_text(dir + "/existing-prs.json"))
    [_, "pr", "create", ..] if @fs.exists(dir + "/fail-pr") =>
      fail("HTTP 502: bad gateway")
    [_, "pr", "create", .., "--body-file", "-"] => {
      let body = @stdio.stdin.text.read_all()
      assert_true(body.length() <= 65_536)
      append(dir + "/pr-bodies.jsonl", Json::string(body).stringify())
      println("https://github.com/example/repo/pull/7")
    }
    [_, "pr", "create", ..] => println("https://github.com/example/repo/pull/7")
    _ => fail("unexpected gh call: \{args.join(" ")}")
  }
}

///|
/// Run git in `cwd` with a fixed identity and return its output.
async fn git(cwd : String, args : Array[String]) -> String {
  let output = @async.with_timeout(60000, () => {
    @process.run(
      "git",
      [
        "-c", "user.name=fixture", "-c", "user.email=fixture@example.com", "-c",
        "commit.gpgsign=false", ..args,
      ],
      cwd~,
      stdin=Empty,
      stdout=Collect,
      stderr=Collect,
      accepted_exit_code=code => code == 0,
    )
  })
  output.stdout_text()
}

///|
/// The sweep against the fake host, in a real repository whose `origin` is a
/// local bare repository and whose `gh` is the stub above.
async fn verify_simplify(root : String, temp : String, exe : String) -> Unit {
  let artifact = compile(root, temp, "simplify")
  let repo = temp + "/simplify-repo"
  let origin = temp + "/simplify-origin.git"
  for dir in ["alpha/nested", "beta", "delta", "gamma", "empty"] {
    @fs.mkdir(repo + "/" + dir, recursive=true)
  }
  write(repo + "/README.md", "fixture\n")
  write(repo + "/alpha/moon.pkg", "")
  write(repo + "/alpha/a.mbt", "fn a() -> Int {\n  1\n}\n")
  write(repo + "/alpha/b.mbt", "fn b() -> Int {\n  2\n}\n")
  write(repo + "/alpha/generated_x.mbt", "fn x() -> Int {\n  3\n}\n")
  write(repo + "/alpha/pkg.generated.mbti", "package \"alpha\"\n")
  write(repo + "/alpha/nested/moon.pkg", "")
  write(repo + "/alpha/nested/n.mbt", "fn n() -> Int {\n  4\n}\n")
  write(repo + "/beta/moon.pkg", "")
  write(repo + "/beta/b.mbt", "fn b() -> Int {\n  5\n}\n")
  write(repo + "/delta/moon.pkg", "")
  write(repo + "/delta/d.mbt", "fn d() -> Int {\n  6\n}\n")
  write(repo + "/gamma/moon.pkg.json", "{}\n")
  write(repo + "/gamma/g.mbt", "fn g() -> Int {\n  7\n}\n")
  write(repo + "/empty/moon.pkg", "")
  // An uneven inventory must still give all 16 scouts a package.
  for index in 1..<=16 {
    @fs.mkdir(repo + "/queue/p\{index}", recursive=true)
    write(repo + "/queue/p\{index}/moon.pkg", "")
    write(repo + "/queue/p\{index}/q.mbt", "fn q() -> Int {\n  1\n}\n")
  }
  for index in 1..<=24 {
    write(repo + "/queue/p1/extra\{index}.mbt", "// extra source\n")
  }
  ignore(git(repo, ["init", "-q", "-b", "main"]))
  ignore(git(repo, ["add", "-A"]))
  ignore(git(repo, ["commit", "-q", "-m", "fixture"]))
  ignore(git(temp, ["init", "-q", "--bare", origin]))
  ignore(git(repo, ["remote", "add", "origin", origin]))
  ignore(git(repo, ["push", "-q", "origin", "main"]))
  ignore(git(repo, ["remote", "set-head", "origin", "main"]))
  let head = git(repo, ["rev-parse", "HEAD"]).trim().to_owned()
  // The commits the scripted workers report, one per package, off HEAD.
  let commits : Map[String, String] = Map([])
  for index, dir in ["alpha", "alpha/nested", "beta", "gamma"] {
    ignore(git(repo, ["checkout", "-q", "-b", "work-\{index}", head]))
    let file = match dir {
      "alpha" => "alpha/a.mbt"
      "alpha/nested" => "alpha/nested/n.mbt"
      "beta" => "beta/b.mbt"
      _ => "gamma/g.mbt"
    }
    append(repo + "/" + file, "// simplified")
    ignore(git(repo, ["commit", "-q", "-am", "simplify \{dir}"]))
    commits[dir] = git(repo, ["rev-parse", "HEAD"]).trim().to_owned()
    commits["branch:\{dir}"] = "work-\{index}"
    ignore(git(repo, ["checkout", "-q", "main"]))
  }
  let bin = temp + "/simplify-bin"
  let calls = temp + "/simplify-gh"
  @fs.mkdir(bin)
  @fs.mkdir(calls)
  @fs.symlink(target=exe, bin + "/gh")
  guard @env.get_env_var("PATH") is Some(path) else {
    fail("Test runner needs PATH for moonrun")
  }
  let extra_env : Map[String, String] = {
    "PATH": bin + ":" + path,
    "OPENSEEK_GH_FIXTURE": calls,
  }
  for
    mode in [
      "simplify-publish", "simplify-limit", "simplify-incomplete", "simplify-unmergeable",
      "simplify-refused", "simplify-review-recovered", "simplify-review-missing",
      "simplify-pr-fails", "simplify-parallel", "simplify-contended", "simplify-transient",
      "simplify-bad-number", "simplify-subdir", "simplify-dirty", "simplify-ahead",
      "simplify-master", "simplify-unavailable", "simplify-rounds", "simplify-cap",
      "simplify-empty", "simplify-bad-rounds", "simplify-interrupted", "simplify-local",
    ] {
    let host = fake_host("simplify", mode)
    host.fixture["head"] = head
    for dir, commit in commits {
      host.fixture[dir] = commit
    }
    if @fs.exists(calls + "/gh.jsonl") {
      @fs.remove(calls + "/gh.jsonl")
    }
    match mode {
      "simplify-contended" => host.running.push("unrelated-job")
      "simplify-transient" =>
        for index in 0..<15 {
          host.running.push("unrelated-\{index}")
        }
      "simplify-dirty" => {
        ignore(git(repo, ["rm", "-q", "alpha/a.mbt"]))
        append(repo + "/alpha/b.mbt", "// local edit")
      }
      "simplify-master" => {
        ignore(git(origin, ["branch", "master", head]))
        ignore(git(origin, ["symbolic-ref", "HEAD", "refs/heads/master"]))
        ignore(git(origin, ["branch", "-D", "main"]))
      }
      "simplify-unavailable" =>
        ignore(git(repo, ["remote", "remove", "origin"]))
      "simplify-pr-fails" => write(calls + "/fail-pr", "")
      "simplify-ahead" => {
        // An unrelated populated submodule cannot be reached during the sweep.
        ignore(
          git(repo, [
            "-c", "protocol.file.allow=always", "submodule", "add", "-q", "-b", "main",
            origin, "sub",
          ]),
        )
        ignore(
          git(repo + "/sub", [
            "remote",
            "set-url",
            "origin",
            temp + "/unreachable",
          ]),
        )
        ignore(git(repo, ["config", "fetch.recurseSubmodules", "true"]))
        ignore(git(repo, ["rm", "-q", "beta/moon.pkg"]))
        ignore(git(repo, ["commit", "-q", "-am", "local commit"]))
        // A publish run must refresh a stale tracking ref.
        ignore(git(repo, ["update-ref", "refs/remotes/origin/main", "HEAD"]))
        write(repo + "/.git/FETCH_HEAD", commits["alpha"] + "\t\tprior fetch\n")
      }
      _ => ()
    }
    let args = match mode {
      "simplify-publish" | "simplify-pr-fails" =>
        ["--pr", "--scouts", "2", "--max-prs", "8", "--", "pattern", "matching"]
      "simplify-rounds" => ["2", "--no-pr"]
      "simplify-cap" | "simplify-interrupted" =>
        ["1", "--rounds", "4", "--no-pr"]
      "simplify-empty" => ["1", "--rounds", "4", "--no-pr", "--path", "queue"]
      "simplify-bad-rounds" => ["--rounds", "5"]
      "simplify-limit" => ["--no-pr", "--max-prs", "2", "--rounds", "1"]
      "simplify-dirty" | "simplify-local" =>
        ["--no-pr", "--path", "alpha", "--max-prs", "1"]
      "simplify-ahead" => ["--path", "beta"]
      "simplify-master" => ["--path", "alpha", "--max-prs", "1"]
      "simplify-incomplete" => ["--no-pr", "--path", "beta"]
      "simplify-unmergeable" => ["--no-pr", "--path", "delta"]
      "simplify-review-missing" | "simplify-review-recovered" =>
        ["1", "--no-pr", "--path", "alpha", "--path", "beta"]
      "simplify-refused" => ["--no-pr", "--path", "alpha"]
      "simplify-parallel" | "simplify-contended" | "simplify-transient" =>
        ["--no-pr", "--path", "queue"]
      "simplify-bad-number" => ["--max-prs", "17"]
      _ => []
    }
    let cwd = if mode == "simplify-subdir" { repo + "/alpha" } else { repo }
    let before = git(repo, ["status", "--porcelain=v1"])
    let before_head = git(repo, ["rev-parse", "HEAD"])
    let (code, output) = run_against(
      Some(host),
      artifact,
      args,
      cwd~,
      extra_env~,
    )
    match mode {
      "simplify-dirty" => {
        assert_eq(git(repo, ["status", "--porcelain=v1"]), before)
        assert_eq(
          @fs.read_text(repo + "/alpha/b.mbt"),
          "fn b() -> Int {\n  2\n}\n// local edit\n",
        )
        ignore(
          git(repo, [
            "restore", "--source=HEAD", "--staged", "--worktree", "alpha",
          ]),
        )
      }
      "simplify-pr-fails" => @fs.remove(calls + "/fail-pr")
      "simplify-ahead" => {
        assert_eq(
          @fs.read_text(repo + "/.git/FETCH_HEAD"),
          commits["alpha"] + "\t\tprior fetch\n",
        )
        assert_eq(git(repo, ["rev-parse", "HEAD"]), before_head)
        assert_eq(git(repo, ["status", "--porcelain=v1"]), before)
        ignore(git(repo, ["submodule", "deinit", "-q", "-f", "--", "sub"]))
        ignore(git(repo, ["config", "--unset", "fetch.recurseSubmodules"]))
        ignore(git(repo, ["reset", "-q", "--hard", head]))
      }
      _ => ()
    }
    let labels = host.starts.map(start => {
      match start {
        { "label": String(label), .. } => label
        _ => ""
      }
    })
    let gh_calls = read_calls(calls + "/gh.jsonl")
    let (succeeds, expected) : (Bool, Array[String]) = match mode {
      "simplify-publish" => {
        // Every worker starts before the first review.
        assert_eq(labels, [
          "simplify:scout-1", "simplify:scout-2", "simplify:alpha", "simplify:alpha/nested",
          "simplify:beta", "simplify:delta", "simplify:gamma", "simplify:review-1",
          "simplify:review-3",
        ])
        guard host.starts.filter_map(start => {
            match start {
              {
                "label": "simplify:alpha",
                "worktree": { "name": String(name), .. },
                ..
              } => Some(name)
              _ => None
            }
          })
          is [name] else {
          fail("no alpha worker")
        }
        // The accepted change is on origin, under a branch its commit keeps
        // apart from later sweeps, and its PR targets the default branch by
        // name in origin's repository.
        let pushed = "simplify/\{name}-\{commits["alpha"][:8]}"
        assert_eq(
          git(origin, ["rev-parse", "refs/heads/\{pushed}"]).trim(),
          commits["alpha"],
        )
        assert_eq(gh_calls.length(), 3, msg=output)
        // The body lists candidates with their lines and keeps the
        // reviewer's line breaks.
        guard gh_calls[2] is [.., "--body", String(body)] else {
          fail("no PR body")
        }
        assert_true(body.contains("- `alpha/a.mbt:1`: pattern"), msg=body)
        assert_true(
          body.contains("behavior unchanged\nboth rewrites keep the order"),
          msg=body,
        )
        // The published change's local worker branch is gone; the rejected
        // one's stays for inspection.
        assert_eq(git(repo, ["branch", "--list", "work-0"]).trim(), "")
        assert_eq(git(repo, ["branch", "--list", "work-2"]).trim(), "work-2")
        assert_true(
          gh_calls[0] is ["repo", "view", String(url), ..] && url == origin,
          msg=gh_calls[0].stringify(),
        )
        assert_true(
          gh_calls[2]
          is [
            "pr",
            "create",
            "--repo",
            "example/repo",
            "--base",
            "main",
            "--head",
            String(branch),
            "--title",
            "refactor(alpha): simplify",
            ..,
          ] &&
          branch == pushed,
          msg=gh_calls[2].stringify(),
        )
        (
          true,
          [
            "alpha: candidates=2 worker=committed \{commits["alpha"][:10]} review=accepted pr=https://github.com/example/repo/pull/7",
            "alpha/nested: candidates=1 worker=reported partial: simplified alpha/nested review=- pr=-",
            "validation (alpha): worker: automatic post-edit moon check timed out on 2 edit(s)",
            "validation (alpha): worker: package checks passed on retry",
            "validation (alpha): reviewer: subprocess test denied on both base and head\nPackage check passed.",
            "validation (alpha): reviewer unresolved: could not verify subprocess behavior",
            "validation (alpha/nested): worker: moon test blocked by missing executable",
            "beta: candidates=1 worker=committed",
            "review=rejected",
            "  rejected: loosens an invariant\n  - beta/b.mbt:1: adds mut",
            "kept locally: work-2 (git branch -D work-2)",
            "delta: candidates=1 worker=nothing changed",
            "gamma: candidates=1 worker=started from",
            "packages=21 chosen=5 prs=1 accepted=1 rejected=1 skipped=3 tokens=108",
          ],
        )
      }
      "simplify-rounds" | "simplify-cap" => {
        let cap = mode == "simplify-cap"
        let workers = labels.filter(label => {
          !label.has_prefix("simplify:scout-") &&
          !label.has_prefix("simplify:review-")
        })
        let expected_workers = [
          "simplify:alpha", "simplify:alpha/nested", "simplify:beta", "simplify:delta",
        ]
        if !cap {
          expected_workers.push("simplify:gamma")
        }
        assert_eq(workers, expected_workers)
        assert_eq(labels.filter(l => l.has_prefix("simplify:review-")), [
          "simplify:review-1", "simplify:review-3",
        ])
        assert_eq(
          labels.filter(l => l.has_prefix("simplify:scout-")).length(),
          if cap {
            1
          } else {
            2
          },
        )
        (
          true,
          [
            if cap {
              "rounds=4 remaining=1 stop=round limit"
            } else {
              "rounds=3 remaining=0 stop=queue empty"
            },
          ],
        )
      }
      "simplify-empty" => {
        assert_eq(labels, ["simplify:scout-1"])
        (true, ["rounds=0 remaining=0 stop=queue empty"])
      }
      "simplify-bad-rounds" => {
        assert_eq(labels, [])
        (false, ["--rounds takes a number from 1 to 4"])
      }
      "simplify-interrupted" => {
        assert_eq(labels, [
          "simplify:scout-1", "simplify:alpha", "simplify:alpha/nested", "simplify:beta",
          "simplify:delta",
        ])
        (false, ["rounds=4 remaining=1 stop=incomplete"])
      }
      "simplify-limit" => {
        assert_eq(
          labels.filter(label => !label.has_prefix("simplify:scout-")),
          ["simplify:alpha", "simplify:review-1", "simplify:alpha/nested"],
        )
        assert_eq(gh_calls.length(), 0, msg=output)
        (
          false,
          [
            "review=unreviewed: no verdict line", "packages=21 chosen=2 prs=0 accepted=0 rejected=0 skipped=1",
          ],
        )
      }
      "simplify-incomplete" => {
        assert_eq(labels, ["simplify:scout-1", "simplify:beta"])
        (
          false,
          [
            "beta: candidates=1 worker=no worktree (failed: step limit)", "packages=1 chosen=1",
            "the sweep is incomplete: the worker for beta did not report",
          ],
        )
      }
      "simplify-unmergeable" =>
        (
          true,
          [
            "delta: candidates=1 worker=not mergeable: changed delta/moon.pkg outside the allowed paths review=- pr=-",
            "skipped=1",
          ],
        )
      "simplify-refused" =>
        (
          false,
          [
            "review not started: error: script start quota exhausted", "the review of alpha was not started",
          ],
        )
      "simplify-review-missing" | "simplify-review-recovered" => {
        assert_eq(labels, [
          "simplify:scout-1", "simplify:alpha", "simplify:review-1", "simplify:review-1",
          "simplify:alpha/nested", "simplify:beta", "simplify:review-3",
        ])
        if mode == "simplify-review-missing" {
          (
            false,
            [
              "remaining=0 stop=incomplete unreviewed=1", "the review of alpha did not report after two attempts",
            ],
          )
        } else {
          (
            true,
            [
              "remaining=0 stop=queue empty unreviewed=0", "accepted=1 rejected=1",
            ],
          )
        }
      }
      "simplify-pr-fails" =>
        (
          // The report is still printed, and the failure ends the run.
          false,
          [
            "but gh pr create failed", "packages=21 chosen=5 prs=0 accepted=1 rejected=1",
            "the sweep is incomplete: alpha: pushed to simplify/",
          ],
        )
      "simplify-parallel" | "simplify-contended" | "simplify-transient" => {
        assert_eq(
          labels.filter(label => label.has_prefix("simplify:scout-")).length(),
          16,
        )
        assert_eq(
          host.peak_workers,
          if mode == "simplify-contended" {
            15
          } else {
            16
          },
        )
        let workers = labels.filter(label => label.has_prefix("simplify:queue/"))
        assert_eq(workers.length(), 16)
        for index in 1..<=16 {
          assert_true(workers.contains("simplify:queue/p\{index}"))
        }
        (true, ["packages=16 chosen=16 prs=0 accepted=0 rejected=0 skipped=16"])
      }
      "simplify-bad-number" =>
        (false, ["--max-prs takes a number from 1 to 16"])
      "simplify-subdir" =>
        (false, ["run this from the repository root, not alpha/"])
      "simplify-dirty" =>
        (
          true,
          [
            "base=origin/main commit=\{head}",
            "alpha: candidates=2 worker=committed",
            "review=accepted",
          ],
        )
      "simplify-ahead" =>
        (
          true,
          [
            "base=origin/main commit=\{head}",
            "beta: candidates=1 worker=committed",
            "review=rejected",
          ],
        )
      "simplify-master" => {
        assert_true(
          gh_calls[2]
          is [.., "--base", "master", "--head", _, "--title", _, "--body", _],
        )
        (true, ["base=origin/master commit=\{head}", "prs=1"])
      }
      "simplify-local" =>
        (true, ["base=HEAD commit=\{head}", "review=accepted"])
      _ => (false, ["ls-remote"])
    }
    if mode
      is ("simplify-bad-number" | "simplify-subdir" | "simplify-unavailable") {
      // Preflight stops the run before any child starts.
      assert_eq(labels, [], msg=output)
    }
    assert_eq(code == 0, succeeds, msg=output)
    for part in expected {
      assert_true(
        output.contains(part),
        msg="\{mode}: missing \{part}\n\{output}",
      )
    }
    if mode == "simplify-cap" || mode == "simplify-pr-fails" {
      let id = output
        .split("\n")
        .filter_map(l => l.strip_prefix("checkpoint="))
        .head()
        .unwrap()
        .split(" ")
        .head()
        .unwrap()
        .to_owned()
      let offset = host.starts.length()
      if mode == "simplify-cap" {
        let lock = @fs.open(
          "\{cwd}/.openseek/simplify-runs/\{id}/lock",
          mode=ReadWrite,
        )
        guard lock.try_lock(Exclusive) else {
          fail("test could not acquire checkpoint lock")
        }
        let (locked, busy) = run_against(
          Some(host),
          artifact,
          ["--resume", id],
          cwd~,
          extra_env~,
        )
        lock.close()
        assert_true(locked != 0 && busy.contains("already active"), msg=busy)
        assert_eq(host.starts.length(), offset)
      }
      if mode == "simplify-pr-fails" {
        write(
          calls + "/existing-prs.json",
          Json::array([
            {
              "headRefOid": Json::string(commits["alpha"]),
              "isCrossRepository": false,
              "url": "https://github.com/example/repo/pull/7",
            },
          ]).stringify(),
        )
      }
      let (code, resumed) = run_against(
        Some(host),
        artifact,
        ["--resume", id],
        cwd~,
        extra_env~,
      )
      assert_eq(code, 0, msg=resumed)
      assert_true(
        resumed.contains("rounds=1 remaining=0 stop=queue empty unreviewed=0"),
        msg=resumed,
      )
      if mode == "simplify-cap" {
        assert_eq(host.starts[offset:].length(), 1)
        assert_true(host.starts[offset] is { "label": "simplify:gamma", .. })
      } else {
        assert_eq(host.starts.length(), offset)
        assert_true(resumed.contains("prs=1 accepted=1"))
        assert_eq(
          read_calls(calls + "/gh.jsonl")
          .filter(row => row is ["pr", "create", ..])
          .length(),
          1,
        )
      }
      let after_resume = host.starts.length()
      let (code, done) = run_against(
        Some(host),
        artifact,
        ["--resume", id],
        cwd~,
        extra_env~,
      )
      assert_eq(code, 0, msg=done)
      assert_true(
        done.contains("rounds=0 remaining=0 stop=queue empty"),
        msg=done,
      )
      assert_eq(host.starts.length(), after_resume)
    }
    println("simplify: \{mode} passed")
  }
  // Inventory only needs trees. Keep the blobs missing and disable the
  // transport entirely, including the one git ls-remote would use on ".".
  let partial = temp + "/simplify-partial"
  ignore(git(origin, ["config", "uploadpack.allowFilter", "true"]))
  ignore(
    git(temp, [
      "clone", "-q", "--no-local", "--filter=blob:none", "--no-checkout", origin,
      partial,
    ]),
  )
  ignore(git(partial, ["update-ref", "refs/remotes/origin/main", head]))
  ignore(git(partial, ["config", "protocol.file.allow", "never"]))
  ignore(git(partial, ["config", "protocol.version", "0"]))
  let list_objects = ["rev-list", "--objects", "--all", "--missing=print"]
  let before = git(partial, list_objects)
  assert_true(before.contains("\n?"), msg="expected a clone with missing blobs")
  let host = fake_host("simplify", "simplify-offline")
  host.fixture["head"] = head
  let (code, output) = run_against(
    Some(host),
    artifact,
    ["--no-pr", "--path", "delta"],
    cwd=partial,
    extra_env~,
  )
  assert_eq(code, 0, msg=output)
  assert_true(
    output.contains("base=origin/master commit=\{head}") &&
    output.contains("packages=1 chosen=1"),
    msg=output,
  )
  assert_eq(git(partial, list_objects), before)
  println("simplify: offline blobless checkout passed")
}
