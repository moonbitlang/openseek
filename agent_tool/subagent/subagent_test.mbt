///|
fn kinds() -> Array[@subagent.Kind] {
  [
    {
      name: "explore",
      ceiling: 40,
      validate: report => Ok(report),
      takes_instructions: true,
      changes_code: false,
    },
    {
      name: "change",
      ceiling: 40,
      validate: report => Ok(report),
      takes_instructions: false,
      changes_code: true,
    },
  ]
}

///|
async fn launcher_and_runtime(
  group : @async.TaskGroup,
  max_live? : Int32,
  script~ : String = "process.stdin.resume()",
) -> (@agent_subagent.Launcher, @bgjobs.BgJobRuntime) {
  let root = @fs.tmpdir(prefix="openseek-subagent-tool-")
  group.add_defer(() => @fs.remove(root, recursive=true))
  let runtime = @bgjobs.BgJobRuntime(AgentTaskScope(group))
  let launcher = @agent_subagent.Launcher(
    AgentTaskScope(group),
    runtime~,
    children=ChildSession(root~, parent="p"),
    program="node",
    args=["-e", script, "--"],
    result_dir="\{root}/results",
    max_live?,
  )
  (launcher, runtime)
}

///|
async fn call(
  tool : @agent_tool.AgentToolDefinition,
  arguments : Json,
) -> @agent_tool.ToolOutput {
  guard tool.execute is Async(execute) else { fail("subagent should be async") }
  guard execute(arguments) is Respond(output) else {
    fail("subagent should respond")
  }
  output
}

///|
async test "subagent starts a child and answers with its job at once" {
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      let (launcher, runtime) = launcher_and_runtime(group)
      let tool = @subagent.definition(launcher, kinds())
      let output = call(tool, {
        "kind": "explore",
        "input": { "query": "where is X" },
        "label": "find X",
      })
      assert_false(output.is_error)
      guard output.data is Some({ "job_id": String(job_id), .. }) else {
        fail("expected job data")
      }
      assert_true(output.content.contains("job_wait (job_ids=[\"\{job_id}\"])"))
      assert_true(runtime.snapshot(job_id) is Some({ status: Running, .. }))
      assert_true(runtime.stop(job_id))
    })
  })
}

///|
async test "subagent refuses an unknown kind and a missing input" {
  @async.with_task_group(group => {
    let (launcher, runtime) = launcher_and_runtime(group)
    let tool = @subagent.definition(launcher, kinds())
    let unknown = call(tool, { "kind": "worker", "input": {} })
    assert_true(unknown.is_error)
    assert_true(unknown.content.contains("one of explore"))
    let missing = call(tool, { "kind": "explore" })
    assert_true(missing.is_error && missing.content.contains("input object"))
    assert_true(runtime.list() is [])
  })
}

///|
async test "subagent says when the session's slots are full" {
  @async.with_task_group(group => {
    let (launcher, runtime) = launcher_and_runtime(group, max_live=1)
    let tool = @subagent.definition(launcher, kinds())
    let first = call(tool, { "kind": "explore", "input": { "query": "a" } })
    guard first.data is Some({ "job_id": String(job_id), .. }) else {
      fail("expected the first to start")
    }
    let second = call(tool, { "kind": "explore", "input": { "query": "b" } })
    assert_true(second.is_error)
    assert_true(second.data is Some({ "reason": "capacity", .. }))
    assert_true(second.content.contains("Nothing was started"))
    assert_true(runtime.stop(job_id))
  })
}

///|
/// A child's budget is always bounded by its kind's ceiling: an omitted
/// budget is the ceiling, never the engine's own default, and a larger one
/// is capped.
async test "subagent bounds every child's step budget by its kind's ceiling" {
  @async.with_timeout(5000, () => {
    for (requested, expected) in [(None, 40), (Some(10), 10), (Some(500), 40)] {
      @async.with_task_group(group => {
        let (launcher, runtime) = launcher_and_runtime(
          group,
          script=(
            // language = javascript
            #|require('node:readline').createInterface({input: process.stdin}).once('line', line => {
            #|  require('node:fs').writeFileSync(1, line);
            #|  process.exit(0);
            #|});
          ),
        )
        let tool = @subagent.definition(launcher, kinds())
        let arguments : Json = match requested {
          Some(steps) =>
            { "kind": "explore", "input": { "query": "q" }, "max_steps": steps }
          None => { "kind": "explore", "input": { "query": "q" } }
        }
        guard call(tool, arguments).data
          is Some({ "job_id": String(job_id), .. }) else {
          fail("expected the child to start")
        }
        runtime.wait_any([job_id])
        guard runtime.read_output(job_id) is Some(line) else {
          fail("expected the child's request")
        }
        let request = @json.parse(line)
        assert_true(
          request is { "limits": { "max_steps": Number(steps, ..), .. }, .. } &&
          steps == expected.to_double(),
          msg=line,
        )
      })
    }
  })
}

///|
async test "only a kind that changes code takes a worktree, and it must" {
  @async.with_task_group(group => {
    let (launcher, runtime) = launcher_and_runtime(group)
    let tool = @subagent.definition(launcher, kinds())
    let missing = call(tool, { "kind": "change", "input": { "task": "t" } })
    assert_true(missing.is_error && missing.content.contains("needs worktree"))
    let malformed = call(tool, {
      "kind": "change",
      "input": { "task": "t" },
      "worktree": { "name": "x", "allowed_paths": [1] },
    })
    assert_true(
      malformed.is_error && malformed.content.contains("needs worktree"),
    )
    let stray = call(tool, {
      "kind": "explore",
      "input": { "query": "q" },
      "worktree": { "name": "x", "allowed_paths": ["lib"] },
    })
    assert_true(
      stray.is_error && stray.content.contains("only a kind that changes code"),
    )
    assert_true(runtime.list() is [])
  })
}

///|
/// A child of a kind that reads no instructions is refused at once, with
/// what to do instead, rather than with a retry that can never succeed.
async test "subagent_send refuses a kind that takes no instructions" {
  @async.with_task_group(group => {
    let (launcher, runtime) = launcher_and_runtime(group)
    let kinds : Array[@subagent.Kind] = [
      {
        name: "review",
        ceiling: 40,
        validate: report => Ok(report),
        takes_instructions: false,
        changes_code: false,
      },
    ]
    let start = @subagent.definition(launcher, kinds)
    let send = @subagent.send_definition(launcher, kinds)
    let started = call(start, { "kind": "review", "input": { "goal": "g" } })
    guard started.data is Some({ "job_id": String(job_id), .. }) else {
      fail("expected the review to start")
    }
    let refused = call(send, { "job_id": job_id, "message": "narrow it" })
    assert_true(refused.is_error)
    assert_true(refused.content.contains("takes no instructions"))
    assert_false(refused.content.contains("retry"))
    assert_true(runtime.stop(job_id))
  })
}

///|
/// A subagent inherits the parent session's thinking mode when `thinking` is
/// omitted (or null), and overrides it via `--thinking <mode>` when given.
async test "subagent forwards thinking override on argv and omits it when absent" {
  @async.with_timeout(10000, () => {
    let cases : Array[(Json?, String?)] = [
      (None, None),
      (Some(Json::null()), None),
      (Some(Json::string("no")), Some("no")),
      (Some(Json::string("low")), Some("low")),
      (Some(Json::string("high")), Some("high")),
      (Some(Json::string("max")), Some("max")),
    ]
    for case in cases {
      let (requested, expected) = case
      @async.with_task_group(group => {
        let (launcher, runtime) = launcher_and_runtime(
          group,
          script=(
            // language = javascript
            #|require('node:readline').createInterface({input: process.stdin}).once('line', () => {
            #|  require('node:fs').writeFileSync(1, JSON.stringify(process.argv.slice(1)));
            #|  process.exit(0);
            #|});
          ),
        )
        let tool = @subagent.definition(launcher, kinds())
        let arguments : Map[String, Json] = {
          "kind": "explore",
          "input": { "query": "q" },
        }
        if requested is Some(value) {
          arguments["thinking"] = value
        }
        let output = call(tool, Json::object(arguments))
        assert_false(output.is_error, msg=output.content)
        guard output.data is Some({ "job_id": String(job_id), .. }) else {
          fail("expected the child to start")
        }
        runtime.wait_any([job_id])
        guard runtime.read_output(job_id) is Some(raw) else {
          fail("expected the child's argv")
        }
        let argv : Array[String] = @json.from_json(@json.parse(raw))
        let flag_index = argv.search("--thinking")
        match expected {
          None => {
            assert_eq(flag_index, None)
            guard runtime.snapshot(job_id) is Some(snapshot) else {
              fail("expected job snapshot")
            }
            assert_false(snapshot.command.contains("--thinking"))
          }
          Some(mode) => {
            guard flag_index is Some(index) else {
              fail("expected --thinking in argv: \{raw}")
            }
            assert_eq(argv.get(index + 1), Some(mode))
            guard runtime.snapshot(job_id) is Some(snapshot) else {
              fail("expected job snapshot")
            }
            assert_true(snapshot.command.contains("--thinking \{mode}"))
          }
        }
      })
    }
  })
}

///|
async test "subagent refuses an invalid thinking mode" {
  @async.with_task_group(group => {
    let (launcher, runtime) = launcher_and_runtime(group)
    let tool = @subagent.definition(launcher, kinds())
    for bad in [Json::string("medium"), Json::string(""), Json::number(1.0)] {
      let output = call(tool, {
        "kind": "explore",
        "input": { "query": "q" },
        "thinking": bad,
      })
      assert_true(output.is_error)
      assert_true(output.content.contains("no, low, high, or max"))
    }
    assert_true(runtime.list() is [])
  })
}

///|
async test "script subagent tool exposes thinking in schema and forwards it" {
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      let (launcher, runtime) = launcher_and_runtime(
        group,
        script=(
          // language = javascript
          #|require('node:readline').createInterface({input: process.stdin}).once('line', () => {
          #|  require('node:fs').writeFileSync(1, JSON.stringify(process.argv.slice(1)));
          #|  process.exit(0);
          #|});
        ),
      )
      let binding = @subagent.program_binding(launcher, runtime, kinds(), () => {
        Json::null()
      })("program-1")
      guard binding.tools.find("subagent") is Some(tool) else {
        fail("expected program subagent tool")
      }
      assert_true(
        tool.schema.0
        is {
          "properties": {
            "thinking": { "enum": ["no", "low", "high", "max"], .. },
            ..
          },
          ..
        },
      )
      let output = call(tool, {
        "kind": "explore",
        "input": { "query": "q" },
        "thinking": "low",
      })
      assert_false(output.is_error, msg=output.content)
      guard output.data is Some({ "job_id": String(job_id), .. }) else {
        fail("expected the script child to start")
      }
      runtime.wait_any([job_id])
      guard runtime.read_output(job_id) is Some(raw) else {
        fail("expected the script child's argv")
      }
      let argv : Array[String] = @json.from_json(@json.parse(raw))
      guard argv.search("--thinking") is Some(index) else {
        fail("expected --thinking in script child argv: \{raw}")
      }
      assert_eq(argv.get(index + 1), Some("low"))
    })
  })
}
