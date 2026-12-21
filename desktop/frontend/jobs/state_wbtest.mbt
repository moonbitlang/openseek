///|
fn fixture_owner(session : String) -> Owner {
  Host(Remote("device-a"), {
    session,
    workspace: Some("/workspace"),
    archived: false,
  })
}

///|
test "scope and selection changes reject stale log replies" {
  let owner = fixture_owner("one")
  let state = {
    ..State::empty(),
    owner: Some(owner),
    watch: Panel,
    epoch: 1,
    read_serial: 3,
    reading: true,
  }
  let emit : @cmd.Emit[Msg] = Emit(_ => @cmd.none)
  let (_, switched) = reconcile(emit, state, Some(fixture_owner("two")), Panel)
  let page : @protocol.JobReadReply = {
    text: "stale",
    start_offset: 0L,
    next_offset: 5L,
    size: 5L,
    more: false,
    output_path: "/log",
  }
  let (_, ignored) = update(emit, Read(1, 3, Ok(page)), switched)
  assert_eq(ignored.text, "")
  let (_, paused) = update(emit, Pause, state)
  let (_, ignored) = update(emit, Read(1, 3, Ok(page)), paused)
  assert_eq(ignored.text, "")
  assert_true(ignored.cursor is None)
  let (_, hidden) = reconcile(emit, state, Some(owner), Unwatched)
  let (_, ignored) = update(emit, Read(1, 3, Ok(page)), hidden)
  assert_eq(ignored.text, "")
  assert_true(ignored.watch is Unwatched)
}

///|
test "display buffer stays bounded and advances the absolute byte cursor" {
  let emit : @cmd.Emit[Msg] = Emit(_ => @cmd.none)
  let state = {
    ..State::empty(),
    text: "x".repeat(262140),
    epoch: 1,
    read_serial: 2,
  }
  let page : @protocol.JobReadReply = {
    text: "你好🙂tail",
    start_offset: 900000L,
    next_offset: 900014L,
    size: 900014L,
    more: false,
    output_path: "/log",
  }
  let (_, next) = update(emit, Read(1, 2, Ok(page)), state)
  assert_eq(next.text.length(), 262144)
  assert_true(next.text.has_suffix("你好🙂tail"))
  assert_eq(next.cursor, Some(900014L))
  assert_true(next.clipped)
}

///|
test "tail command safely quotes host filesystem paths" {
  assert_eq(
    tail_command("//server/share/job.out"),
    "Get-Content -LiteralPath '//server/share/job.out' -Tail 100 -Wait",
  )
  assert_eq(
    tail_command("/tmp/a'b/log.out"),
    "tail -n 100 -f -- '/tmp/a'\\''b/log.out'",
  )
  assert_eq(
    tail_command("C:\\a'b\\log.out"),
    "Get-Content -LiteralPath 'C:\\a''b\\log.out' -Tail 100 -Wait",
  )
}

///|
test "bounded output does not split a surrogate pair at its leading edge" {
  let emit : @cmd.Emit[Msg] = Emit(_ => @cmd.none)
  let state = { ..State::empty(), text: "🙂", epoch: 1, read_serial: 2, }
  let page : @protocol.JobReadReply = {
    text: "x".repeat(262143),
    start_offset: 4L,
    next_offset: 262147L,
    size: 262147L,
    more: false,
    output_path: "/log",
  }
  let (_, next) = update(emit, Read(1, 2, Ok(page)), state)
  assert_eq(next.text, "x".repeat(262143))
}

///|
fn fixture_job(id : String, state : @wire.JobState) -> @protocol.JobView {
  {
    job: {
      generation: "runtime",
      id,
      state,
      revision: 2,
      command: "worker",
      description: None,
      cwd: None,
      started_at_ms: 1L,
      backgrounded_at_ms: 2L,
      finished_at_ms: None,
      last_output_at_ms: None,
      output_file: Some("job.out"),
      output_persistent: true,
      output_bytes: 0L,
      output_chars: 0,
      output_truncated: false,
      invalid_utf8: false,
      output_error: None,
      persistence_error: None,
      cleanup_error: None,
      data: None,
      subagent: None,
    },
    output_path: Some("/job.out"),
    controllable: !state.is_terminal(),
    error: None,
  }
}

///|
test "first-page polling refreshes a selected historical row while paused" {
  let emit : @cmd.Emit[Msg] = Emit(_ => @cmd.none)
  let old = fixture_job("old", Running)
  let current = fixture_job("new", Running)
  let state = {
    ..State::empty(),
    jobs: [current, old],
    selected: Some(("runtime", "old")),
    follow: false,
  }
  let reply : @protocol.JobsListReply = {
    jobs: [current],
    selected: Some(fixture_job("old", Stopped("user"))),
    next_offset: Some(100),
    errors: [],
  }
  let (_, next) = update(emit, Listed(0, 0, Ok(reply)), state)
  assert_true(
    selected_job(next) is Some(view) &&
    view.job.state is Stopped("user") &&
    !view.controllable,
  )
  assert_false(next.follow)
  let (_, page) = update(
    emit,
    Listed(
      0,
      100,
      Ok({
        ..reply,
        jobs: [fixture_job("old", Exited(7))],
        selected: None,
        next_offset: None,
      }),
    ),
    next,
  )
  assert_true(selected_job(page) is Some(view) && view.job.state is Exited(7))
}

///|
test "a selected job on the first page keeps the trace its selected view carries" {
  let emit : @cmd.Emit[Msg] = Emit(_ => @cmd.none)
  // The page lists the job without its trace; `selected` carries it.
  let listed = fixture_job("bg-1", Running)
  let trace : Json = { "ptc_calls": [{ "name": "subagent" }] }
  let full = { ..listed, job: { ..listed.job, data: Some(trace), }, }
  let state = {
    ..State::empty(),
    jobs: [listed],
    selected: Some(("runtime", "bg-1")),
  }
  let reply : @protocol.JobsListReply = {
    jobs: [listed],
    selected: Some(full),
    next_offset: None,
    errors: [],
  }
  let (_, next) = update(emit, Listed(0, 0, Ok(reply)), state)
  assert_eq(next.jobs.length(), 1)
  assert_true(selected_job(next) is Some(view) && view.job.data == Some(trace))
}

///|
fn reading_fixture() -> State {
  {
    ..State::empty(),
    owner: Some(fixture_owner("one")),
    watch: Panel,
    jobs: [fixture_job("bg-1", Running)],
    selected: Some(("runtime", "bg-1")),
    reading: true,
    read_serial: 1,
    reading_state: Some(Running),
    read_budget: 3,
    cursor: Some(0L),
  }
}

///|
fn page_fixture(start : Int64, more : Bool) -> @protocol.JobReadReply {
  {
    text: "next",
    start_offset: start,
    next_offset: start + 4L,
    size: start + 8L,
    more,
    output_path: "/job.out",
  }
}

///|
test "bursts drain within a finite page budget and wait on incomplete UTF8" {
  let emit : @cmd.Emit[Msg] = Emit(_ => @cmd.none)
  let mut state = reading_fixture()
  for n in 0..<4 {
    let (_, next) = update(
      emit,
      Read(0, state.read_serial, Ok(page_fixture(n.to_int64() * 4L, true))),
      state,
    )
    state = next
  }
  assert_eq(state.cursor, Some(16L))
  assert_eq(state.read_budget, 0)
  assert_false(state.reading)
  assert_true(state.catching_up)
  let initial = reading_fixture()
  let partial = { ..page_fixture(0L, true), text: "", next_offset: 0L, }
  let (_, next) = update(emit, Read(0, 1, Ok(partial)), initial)
  assert_false(next.reading)
  assert_eq(next.read_budget, 3)
  assert_true(next.catching_up)
  let (_, failed) = update(emit, Read(0, 1, Err("missing file")), {
    ..reading_fixture(),
    catching_up: true,
  })
  assert_false(failed.catching_up)
  assert_true(failed.read_error is Some(_))
  let (_, polled) = update(emit, Poll, failed)
  assert_false(polled.reading)
}

///|
test "pause and resume keep the outstanding read accounted for" {
  let emit : @cmd.Emit[Msg] = Emit(_ => @cmd.none)
  let initial = reading_fixture()
  let (_, paused) = update(emit, Pause, initial)
  assert_true(paused.reading)
  let (_, resumed) = update(emit, ToggleFollow, paused)
  assert_true(resumed.reading)
  assert_eq(resumed.read_serial, initial.read_serial)
  let (_, ignored) = update(
    emit,
    Read(0, 1, Ok(page_fixture(0L, false))),
    paused,
  )
  assert_false(ignored.reading)
  assert_eq(ignored.cursor, Some(0L))
  let (_, resumed) = update(emit, ToggleFollow, ignored)
  assert_true(resumed.reading)
  assert_eq(resumed.read_serial, 2)
}

///|
test "reload queues behind an old read and can refresh a paused view" {
  let emit : @cmd.Emit[Msg] = Emit(_ => @cmd.none)
  let (_, pending) = update(emit, Reload, {
    ..reading_fixture(),
    follow: false,
  })
  assert_true(pending.reload_pending)
  assert_eq(pending.read_serial, 1)
  let (_, paused) = update(emit, Pause, pending)
  assert_false(paused.reload_pending)
  assert_false(paused.manual_read)
  let (_, hidden) = reconcile(emit, pending, pending.owner, Unwatched)
  assert_false(hidden.reload_pending)
  assert_false(hidden.manual_read)
  assert_false(hidden.reading)
  let (_, reading) = update(
    emit,
    Read(0, 1, Ok(page_fixture(100L, false))),
    pending,
  )
  assert_true(reading.reading)
  assert_false(reading.reload_pending)
  assert_eq(reading.text, "")
  assert_true(reading.cursor is None)
  let (_, result) = update(
    emit,
    Read(0, reading.read_serial, Ok(page_fixture(0L, false))),
    reading,
  )
  assert_eq(result.text, "next")
  assert_false(result.follow)
  assert_false(result.reading)
}

///|
test "terminal jobs drain remaining pages while paused then stop reading" {
  let emit : @cmd.Emit[Msg] = Emit(_ => @cmd.none)
  let view = fixture_job("bg-1", Exited(0))
  let state = {
    ..reading_fixture(),
    jobs: [{ ..view, job: { ..view.job, output_bytes: 8L, }, }],
    reading_state: Some(Exited(0)),
    follow: false,
  }
  let (_, next) = update(emit, Read(0, 1, Ok(page_fixture(0L, true))), state)
  assert_true(next.reading)
  assert_false(next.follow)
  let (_, finished) = update(
    emit,
    Read(0, next.read_serial, Ok(page_fixture(4L, false))),
    next,
  )
  assert_eq(finished.text, "nextnext")
  assert_false(finished.reading)
  assert_true(output_complete(finished, view.job))
  let (_, polled) = update(emit, Poll, finished)
  assert_false(polled.reading)
  assert_true(polled.listing)
  let (_, reload) = update(emit, Reload, polled)
  assert_true(reload.reading)
  assert_true(reload.cursor is None)
  // A later metadata refresh can expose bytes beyond a previously reached EOF.
  let (_, grown) = update(emit, Poll, {
    ..finished,
    jobs: [{ ..view, job: { ..view.job, output_bytes: 12L, }, }],
  })
  assert_true(grown.reading)
}

///|
test "an empty terminal log is read once and read failures require reload" {
  let emit : @cmd.Emit[Msg] = Emit(_ => @cmd.none)
  let state = {
    ..reading_fixture(),
    jobs: [fixture_job("bg-1", Interrupted)],
    reading: false,
    cursor: None,
    follow: false,
  }
  let (_, started) = update(emit, Poll, state)
  assert_true(started.reading)
  let (_, failed) = update(
    emit,
    Read(0, started.read_serial, Err("unreadable")),
    started,
  )
  let (_, polled) = update(emit, Poll, failed)
  assert_false(polled.reading)
  let (_, reload) = update(emit, Reload, polled)
  let empty = {
    ..page_fixture(0L, false),
    text: "",
    next_offset: 0L,
    size: 0L,
  }
  let (_, finished) = update(
    emit,
    Read(0, reload.read_serial, Ok(empty)),
    reload,
  )
  let (_, polled) = update(emit, Poll, finished)
  assert_false(polled.reading)
  assert_eq(polled.cursor, Some(0L))
}

///|
test "stopping and terminal jobs reject repeat stop even if controllable" {
  let emit : @cmd.Emit[Msg] = Emit(_ => @cmd.none)
  let states : Array[@wire.JobState] = [
    Stopping,
    Exited(0),
    Stopped("user"),
    Interrupted,
  ]
  for status in states {
    let view = { ..fixture_job("bg-1", status), controllable: true, }
    let (_, next) = update(emit, Stop, { ..reading_fixture(), jobs: [view], })
    assert_false(next.stopping)
  }
}

///|
test "initial selection prefers an active job and preserves selected history" {
  let emit : @cmd.Emit[Msg] = Emit(_ => @cmd.none)
  let reply : @protocol.JobsListReply = {
    jobs: [fixture_job("done", Exited(0)), fixture_job("live", Running)],
    selected: None,
    next_offset: None,
    errors: [],
  }
  let (_, initial) = update(emit, Listed(0, 0, Ok(reply)), State::empty())
  assert_eq(initial.selected, Some(("runtime", "live")))
  let (_, history) = update(emit, Select("runtime", "done"), initial)
  let (_, refreshed) = update(emit, Listed(0, 0, Ok(reply)), history)
  assert_eq(refreshed.selected, Some(("runtime", "done")))
  let (_, history_only) = update(
    emit,
    Listed(0, 0, Ok({ ..reply, jobs: [reply.jobs[0]], })),
    State::empty(),
  )
  assert_true(history_only.selected is None)
}

///|
test "historical tail commands do not wait for more output" {
  assert_eq(
    tail_command("/tmp/a'b.out", follow=false),
    "tail -n 100 -- '/tmp/a'\\''b.out'",
  )
  assert_eq(
    tail_command("C:\\a'b.out", follow=false),
    "Get-Content -LiteralPath 'C:\\a''b.out' -Tail 100",
  )
  assert_eq(
    job_timing(fixture_job("old", Interrupted).job),
    "End time unavailable",
  )
}

///|
test "interruption requires a fresh EOF even when persisted bytes trail the cursor" {
  let emit : @cmd.Emit[Msg] = Emit(_ => @cmd.none)
  let live = fixture_job("bg-1", Running)
  let state = {
    ..reading_fixture(),
    jobs: [{ ..live, job: { ..live.job, output_bytes: 5L, }, }],
    cursor: Some(10L),
    eof_state: Some(Running),
  }
  let interrupted = {
    ..live,
    job: { ..live.job, state: Interrupted, output_bytes: 5L, },
  }
  let reply : @protocol.JobsListReply = {
    jobs: [interrupted],
    selected: None,
    next_offset: None,
    errors: [],
  }
  let (_, ended) = update(emit, Listed(0, 0, Ok(reply)), state)
  assert_false(output_complete(ended, interrupted.job))
  // A pre-interruption read can arrive late with an old EOF; it cannot finish draining.
  let stale_eof = {
    ..page_fixture(10L, false),
    text: "",
    next_offset: 10L,
    size: 10L,
  }
  let (_, stale) = update(emit, Read(0, 1, Ok(stale_eof)), ended)
  assert_false(output_complete(stale, interrupted.job))
  let (_, polled) = update(emit, Poll, { ..stale, follow: false, })
  assert_true(polled.reading)
  let final_page = {
    ..page_fixture(10L, false),
    text: "last error",
    next_offset: 20L,
    size: 20L,
  }
  let (_, drained) = update(
    emit,
    Read(0, polled.read_serial, Ok(final_page)),
    polled,
  )
  assert_eq(drained.text, "last error")
  assert_true(output_complete(drained, interrupted.job))
  let (_, polled) = update(emit, Poll, drained)
  assert_false(polled.reading)
  let (_, selected) = update(emit, Select("runtime", "bg-1"), drained)
  assert_true(selected.reading)
  assert_true(selected.eof_state is None)
}

///|
fn subagent_job(
  state : @wire.JobState,
  outcome : @wire.SubagentOutcome?,
  usage? : @wire.SubagentUsage,
) -> @wire.JobRecord {
  {
    ..fixture_job("agent", state).job,
    output_bytes: 900L,
    subagent: Some({
      kind: "explore",
      label: "find the parser",
      session: "parent-sr-3",
      launch: Direct,
      outcome,
      usage,
      report: None,
      workspace: InPlace,
    }),
  }
}

///|
/// A subagent's row names the agent's task and says what it achieved and
/// spent, where a command's row gives its process state and output size.
test "a subagent job reads as an agent, not a command" {
  let live = subagent_job(Running, None)
  assert_eq(job_title(live), "explore: find the parser")
  assert_eq(job_status(live), ("Running", "running"))
  assert_eq(job_extent(live), "")
  let reported = subagent_job(
    Exited(0),
    Some(Captured),
    usage=Known(
      steps=Some(12),
      prompt_tokens=1000,
      completion_tokens=200,
      cost_usd=None,
      source=Result,
      unaccounted=None,
    ),
  )
  assert_eq(job_status(reported), ("Reported", "completed"))
  assert_eq(job_extent(reported), "12 steps · 1200 tokens")
  // A stopped child that exited cleanly during its grace is still stopped.
  assert_eq(
    job_status(subagent_job(Exited(0), Some(Stopped))),
    ("Stopped", "stopped"),
  )
  assert_eq(
    job_status(subagent_job(Exited(1), Some(Failed("no key")))),
    ("Failed · no key", "failed"),
  )
  assert_eq(
    job_status(subagent_job(Exited(0), Some(NoReport))),
    ("No report", "failed"),
  )
  // Spend without a step count shows tokens alone; a command keeps bytes.
  let unknown_steps = subagent_job(
    Exited(0),
    Some(Captured),
    usage=Known(
      steps=None,
      prompt_tokens=5,
      completion_tokens=5,
      cost_usd=None,
      source=Result,
      unaccounted=None,
    ),
  )
  assert_eq(job_extent(unknown_steps), "10 tokens")
  let command = fixture_job("cmd", Exited(0)).job
  assert_eq(job_title(command), "worker")
  assert_eq(job_extent(command), "0 B")
}

///|
/// A worker's details say what its worktree held when it was handed over,
/// and why when it could not be taken.
test "a worker's worktree state reads as words" {
  assert_eq(
    worktree_state(Committed(commit="0123456789abcdef0123456789abcdef01234567")),
    ("Worktree: committed 0123456789 on its branch, ready to take", []),
  )
  assert_eq(
    worktree_state(Unmergeable(defects=["changed other/b.txt"])),
    ("Worktree: not mergeable; kept for inspection", ["changed other/b.txt"]),
  )
  assert_eq(
    worktree_state(locale=SimplifiedChinese, NoChanges),
    ("工作树：无改动，已移除", []),
  )
  assert_eq(
    worktree_state(CaptureFailed(reasons=["index.lock exists"])),
    ("Worktree: not captured; files kept", ["index.lock exists"]),
  )
  // A worker whose engine stopped first left no result on its record.
  assert_eq(worktree_state(Working).0, "Worktree: in progress")
  assert_eq(
    worktree_state(ended=true, Working).0,
    "Worktree: no result (engine stopped); resumes on next worker start",
  )
}

///|
test "a summary lists the jobs but never reads their output" {
  let emit : @cmd.Emit[Msg] = Emit(_ => @cmd.none)
  let owner = fixture_owner("one")
  let (_, summary) = reconcile(emit, State::empty(), Some(owner), Summary)
  assert_true(summary.listing)
  let reply : @protocol.JobsListReply = {
    jobs: [fixture_job("bg-1", Running)],
    next_offset: None,
    errors: [],
    selected: None,
  }
  let (_, listed) = update(emit, Listed(summary.epoch, 0, Ok(reply)), summary)
  assert_eq(listed.jobs.length(), 1)
  assert_true(listed.selected == Some(("runtime", "bg-1")))
  assert_false(listed.reading)
  let (_, polled) = update(emit, Poll, listed)
  assert_true(polled.listing)
  assert_false(polled.reading)
  // The panel coming on screen reads the selected job's output.
  let (_, panel) = reconcile(emit, listed, Some(owner), Panel)
  let (_, reading) = update(emit, Poll, { ..panel, listing: false, })
  assert_true(reading.reading)
}

///|
test "first-page polling drops loaded history once a live row leaves it" {
  let emit : @cmd.Emit[Msg] = Emit(_ => @cmd.none)
  let newest = fixture_job("newest", Exited(0))
  let old = fixture_job("old", Running)
  let older = [
    for index in 0..<100 => fixture_job("older-\{index}", Exited(0))
  ]
  let state = {
    ..State::empty(),
    watch: Panel,
    jobs: [old, newest, ..older],
    selected: Some(("runtime", "newest")),
    next_offset: Some(200),
  }
  // The first page still lists the running job, so loaded pages stay.
  let reply : @protocol.JobsListReply = {
    jobs: [old, newest],
    selected: None,
    next_offset: Some(100),
    errors: [],
  }
  let (_, kept) = update(emit, Listed(0, 0, Ok(reply)), state)
  assert_eq(kept.jobs.length(), 102)
  assert_eq(kept.next_offset, Some(200))
  // Once it settles it moves back to a later page the client already read.
  let (_, reset) = update(
    emit,
    Listed(0, 0, Ok({ ..reply, jobs: [newest], })),
    kept,
  )
  assert_eq(reset.jobs.map(view => view.job.id), ["newest"])
  assert_eq(reset.next_offset, Some(100))
}

///|
test "short_job_id expands colliding UUID suffixes and preserves legacy bg-N IDs" {
  let uuid_a = "01950000-0000-7000-8000-111122223333"
  let uuid_b = "01950000-0000-7000-8000-999922223333"
  let uuid_c = "01950000-0000-7000-8001-111122223333"
  let legacy = "bg-42"
  let single = [fixture_job(uuid_a, Running), fixture_job(legacy, Exited(0))]
  assert_eq(short_job_id(uuid_a, single), "bg-…22223333")
  assert_eq(short_job_id(legacy, single), "bg-42")
  assert_eq(short_job_id("custom-id", single), "custom-id")
  // 8-char suffix collision expands by 4 characters to 12.
  let colliding8 = [fixture_job(uuid_a, Running), fixture_job(uuid_b, Running)]
  assert_eq(short_job_id(uuid_a, colliding8), "bg-…111122223333")
  assert_eq(short_job_id(uuid_b, colliding8), "bg-…999922223333")
  // 12-char suffix collision expands by another 4 characters to 16.
  let colliding12 = [fixture_job(uuid_a, Running), fixture_job(uuid_c, Running)]
  assert_eq(short_job_id(uuid_a, colliding12), "bg-…000-111122223333")
  assert_eq(short_job_id(uuid_c, colliding12), "bg-…001-111122223333")
}

///|
test "a controllable job without output_path keeps its full ID and Stop without reading logs" {
  let emit : @cmd.Emit[Msg] = Emit(_ => @cmd.none)
  let full_id = "01950000-0000-7000-8000-111122223333"
  let job_without_log : @protocol.JobView = {
    ..fixture_job(full_id, Running),
    job: { ..fixture_job(full_id, Running).job, output_file: None, },
    output_path: None,
    controllable: true,
  }
  let base = {
    ..State::empty(),
    owner: Some(fixture_owner("one")),
    watch: Panel,
  }
  let reply : @protocol.JobsListReply = {
    jobs: [job_without_log],
    selected: None,
    next_offset: None,
    errors: [],
  }
  let (_, listed) = update(emit, Listed(0, 0, Ok(reply)), base)
  assert_eq(listed.selected, Some(("runtime", full_id)))
  guard selected_job(listed) is Some(view) else {
    fail("expected job without output_path to remain selected")
  }
  assert_eq(view.job.id, full_id)
  assert_true(view.output_path is None)
  assert_true(view.controllable)
  assert_false(listed.reading)
  // Polling and reloading never attempt a log read when output_path is absent.
  let (_, polled) = update(emit, Poll, listed)
  assert_false(polled.reading)
  let (_, reloaded) = update(emit, Reload, polled)
  assert_false(reloaded.reading)
  // Stop remains available even without a log file.
  let (_, stopping) = update(emit, Stop, reloaded)
  assert_true(stopping.stopping)
  let (_, stopped) = update(
    emit,
    Stopped(0, ("runtime", full_id), Ok({ outcome: Stopped, })),
    stopping,
  )
  assert_false(stopped.stopping)
  assert_true(stopped.control_error is None)
}
