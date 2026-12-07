///|
/// Launcher tests against SCRIPTED children: a shell script that reads its
/// request line, finds its `--result-file` and `--session` among the
/// arguments the launcher appends, and `result FIELDS` writes a result
/// answering its request (whose id is the child's session).
///
/// A script that ignores its closed stdin waits with `exec`, so the kill at the
/// end of its grace ends the waiting command too. A command left running would
/// hold the pipes it inherited past its test, and a spawn can inherit a pipe
/// another test creates at the same moment: that test's child would then never
/// read EOF on its stdin.
#cfg(not(platform="windows"))
let preamble : String =
  #|read line
  #|while [ $# -gt 0 ]; do
  #|  case "$1" in
  #|    --result-file) RESULT=$2; shift ;;
  #|    --session) SESSION=$2; shift ;;
  #|  esac
  #|  shift
  #|done
  #|result() { printf '{"version":1,"request_id":"%s",%s}' "$SESSION" "$1" > "$RESULT"; }
  #|

///|
#cfg(not(platform="windows"))
let usage_fields : String =
  #|"usage":{"prompt_tokens":185,"completion_tokens":15,"total_tokens":200,"prompt_cache_hit_tokens":0,"prompt_cache_miss_tokens":185},"steps":3

///|
/// One launcher over a fresh store, and the job events its runtime emitted.
#cfg(not(platform="windows"))
struct Harness {
  launcher : @agent_subagent.Launcher
  runtime : @bgjobs.BgJobRuntime
  root : String
  events : Array[@protocol.JobRecord]
}

///|
#cfg(not(platform="windows"))
async fn harness(
  group : @async.TaskGroup,
  script : String,
  max_live? : Int32,
  max_workers? : Int32,
  delivery_timeout_ms? : Int32,
  reads~ : Bool = true,
  cwd? : String,
  root? : String,
) -> Harness {
  let root = match root {
    Some(root) => root
    None => {
      let root = @fs.tmpdir(prefix="openseek-subagent-")
      group.add_defer(() => @fs.remove(root, recursive=true))
      root
    }
  }
  let events = []
  let runtime = @bgjobs.BgJobRuntime(AgentTaskScope(group), on_job_event=(
    _,
    record,
  ) => events.push(record))
  let launcher = @agent_subagent.Launcher(
    AgentTaskScope(group),
    runtime~,
    children=ChildSession(root~, parent="p"),
    program="sh",
    args=["-c", if reads { preamble + script } else { script }, "sh"],
    result_dir="\{root}/results",
    max_live?,
    max_workers?,
    delivery_timeout_ms?,
    cwd?,
  )
  { launcher, runtime, root, events, }
}

///|
#cfg(not(platform="windows"))
fn accept(report : Json) -> Result[Json, String] {
  Ok(report)
}

///|
#cfg(not(platform="windows"))
async fn Harness::start(self : Harness) -> (String, String) {
  match
    self.launcher.start(
      kind="explore",
      input={ "query": "q" },
      label="scout",
      launch=Direct,
      validate=accept,
    ) {
    Started(job_id~, session~) => (job_id, session)
    Busy => fail("unexpected Busy")
    WorkersBusy(_) => fail("unexpected worker limit")
    Unavailable(reason) => fail("unexpected Unavailable: \{reason}")
  }
}

///|
/// Wait until a child has read its request and signalled it with
/// `touch "$RESULT.reading"`, so a teardown lands while it is truly live.
#cfg(not(platform="windows"))
async fn Harness::reading(self : Harness) -> Unit {
  for _ in 0..<400 {
    let entries = @fs.readdir("\{self.root}/results") catch { _ => [] }
    if entries.any(name => name.has_suffix(".reading")) {
      return
    }
    @async.sleep(25)
  }
  fail("no child started reading")
}

///|
/// The child's settled subagent part, once its job is terminal.
#cfg(not(platform="windows"))
async fn Harness::settled(
  self : Harness,
  job_id : String,
) -> @protocol.SubagentInfo {
  @async.with_timeout(10000, () => self.runtime.wait_any([job_id]))
  guard self.runtime.snapshot(job_id)
    is Some({ status: Exited(_) | Stopped, subagent: Some(info), .. }) else {
    fail("job \{job_id} did not settle")
  }
  info
}

///|
#cfg(not(platform="windows"))
async test "a child that reports is Captured, with its usage and stored report" {
  @async.with_task_group(group => {
    let h = harness(
      group,
      "result '\"status\":\"completed\",\"output\":{\"answer\":\"42\"},\{usage_fields}'",
    )
    let (job_id, session) = h.start()
    let info = h.settled(job_id)
    assert_eq(info.session, session)
    assert_true(info.outcome is Some(Captured))
    assert_true(
      info.usage
      is Some(
        Known(
          steps=Some(3),
          prompt_tokens=185,
          completion_tokens=15,
          source=Result,
          ..
        ),
      ),
    )
    assert_true(info.report is Some(Stored))
    let stored = @json.parse(
      @fs.read_text("\{h.root}/sessions/\{session}/report.json"),
    )
    assert_eq(stored, { "answer": "42" })
    assert_true(h.launcher.report(session) is Some({ "answer": "42", .. }))
    // The result file is the launcher's to clean up; the slot is back.
    assert_true(@fs.readdir("\{h.root}/results") is [])
    assert_eq(h.launcher.live(), 0)
    // The job's record carries the subagent from its first event to its last.
    guard h.events is [first, .., last] else { fail("expected job events") }
    assert_true(first.subagent is Some({ outcome: None, .. }))
    assert_true(last.subagent is Some({ outcome: Some(Captured), .. }))
    assert_false(last.command.contains("--claim"))
  })
}

///|
/// A stopped child is killed promptly and settles as Stopped.
#cfg(not(platform="windows"))
async test "a stopped child is killed and settles as Stopped" {
  @async.with_task_group(group => {
    let h = harness(group, "trap '' TERM; exec sleep 30")
    let (job_id, _) = h.start()
    @async.sleep(200)
    assert_true(h.runtime.stop(job_id))
    let info = h.settled(job_id)
    assert_true(info.outcome is Some(Stopped))
    assert_eq(h.launcher.live(), 0)
  })
}

///|
/// A child that never takes its request is stopped as undelivered.
#cfg(not(platform="windows"))
async test "a request the child never reads is not delivered" {
  @async.with_task_group(group => {
    // The request is far larger than a pipe holds, and the child never
    // reads, so writing it blocks until the delivery deadline.
    let h = harness(
      group,
      "exec sleep 30",
      delivery_timeout_ms=300,
      reads=false,
    )
    let big = "x".repeat(1_000_000)
    let started = h.launcher.start(
      kind="explore",
      input={ "query": big },
      label="never reads",
      launch=Direct,
      validate=accept,
    )
    guard started is Started(job_id~, ..) else { fail("expected Started") }
    let info = h.settled(job_id)
    assert_true(info.outcome is Some(Failed("request not delivered")))
  })
}

///|
#cfg(not(platform="windows"))
async test "a session's slots bound live children, and come back" {
  @async.with_task_group(group => {
    let h = harness(group, "cat >/dev/null", max_live=1)
    let (first, _) = h.start()
    assert_true(
      h.launcher.start(
        kind="explore",
        input={ "query": "q" },
        label="second",
        launch=Direct,
        validate=accept,
      )
      is Busy,
    )
    assert_true(h.runtime.stop(first))
    let _ = h.settled(first)
    let (second, _) = h.start()
    assert_true(h.runtime.stop(second))
  })
}

///|
#cfg(not(platform="windows"))
suberror TeardownSignal {
  TeardownRequested
}

///|
/// Session teardown kills a live child and `finalize` settles it as Stopped.
#cfg(not(platform="windows"))
async test "session teardown stops a live child" {
  let events : Array[@protocol.JobRecord] = []
  @async.with_task_group(group => {
    let h = harness(
      group,
      (
        #|touch "$RESULT.reading"
        #|exec sleep 30
      ),
    )
    group.add_defer(() => {
      @async.protect_from_cancel(() => h.runtime.finalize())
      for record in h.events {
        events.push(record)
      }
    })
    let _ = h.start()
    h.reading()
    raise TeardownRequested
  }) catch {
    TeardownRequested => ()
    error => raise error
  }
  guard events is [.., last] else { fail("expected job events") }
  guard last.subagent is Some({ outcome: Some(Stopped), .. }) else {
    fail("expected Stopped, got \{Repr(last.subagent)}")
  }
}

///|
/// A stop that interrupts a blocked request write is the child's end: the
/// write fails because of the stop, not first.
#cfg(not(platform="windows"))
async test "a stop during delivery is Stopped, not undelivered" {
  @async.with_task_group(group => {
    let h = harness(group, "exec sleep 30", reads=false)
    let big = "x".repeat(1_000_000)
    let started = h.launcher.start(
      kind="explore",
      input={ "query": big },
      label="blocked",
      launch=Direct,
      validate=accept,
    )
    guard started is Started(job_id~, ..) else { fail("expected Started") }
    @async.sleep(100)
    assert_true(h.runtime.stop(job_id))
    let info = h.settled(job_id)
    assert_true(info.outcome is Some(Stopped))
  })
}

///|
/// A closed script starts nothing more, and its live children are asked to
/// stop without its close waiting for them: it runs inside the script's own
/// finish sequence, which shutdown reaches before the children's.
#cfg(not(platform="windows"))
async test "closing a script asks its children to stop and returns at once" {
  @async.with_task_group(group => {
    let h = harness(
      group, "touch \"$RESULT.reading\"; trap '' TERM; exec sleep 30",
    )
    let launch : @protocol.SubagentLaunch = Script(program="program-1", call=0)
    guard h.launcher.start(
        kind="explore",
        input={ "query": "q" },
        label="scout",
        launch~,
        validate=accept,
      )
      is Started(job_id~, ..) else {
      fail("the child did not start")
    }
    h.reading()
    let before = @env.now()
    h.launcher.close_owner("program-1")
    assert_true(@env.now() - before < 1_000UL, msg="close waited for its child")
    assert_true(h.runtime.stop_requested(job_id))
    assert_true(
      h.launcher.start(
        kind="explore",
        input={ "query": "q" },
        label="scout",
        launch=Script(program="program-1", call=1),
        validate=accept,
      )
      is Unavailable(_),
    )
    assert_true(h.settled(job_id).outcome is Some(Stopped))
  })
}
