// The waterfall's geometry: where a bar sits on the axis and how wide it is.
// Pure arithmetic over spans, so it is tested without a browser.

///|
/// A span on a fixed interval, for the axis tests.
fn axis_span(
  id : String,
  start : Int64,
  end : Int64,
) -> @trajectory.TrajectorySpan {
  {
    id,
    parent_id: None,
    session_id: "run",
    title: "main",
    depth: 0,
    kind: ToolExec,
    status: Succeeded,
    label: id,
    started_at_ms: start,
    ended_at_ms: Some(end),
    job_id: (None : String?),
    job_ids: [],
    sequence: (None : Int32?),
    tag: None,
    metadata: (Map([]) : Map[String, @json.Json]),
  }
}

///|
test "waterfall layout places bars by time and keeps short work visible" {
  let span : @trajectory.TrajectorySpan = {
    id: "s",
    parent_id: None,
    session_id: "run",
    title: "main",
    depth: 0,
    kind: ToolExec,
    status: Succeeded,
    label: "tool",
    started_at_ms: 250L,
    ended_at_ms: Some(750L),
    job_id: None,
    job_ids: [],
    sequence: None,
    tag: None,
    metadata: Map([]),
  }
  let row = @trajectory.layout_span(span, 0L, 1_000L, 1_000L)
  assert_eq(row.left_percent, 25.0)
  assert_eq(row.width_percent, 50.0)
  assert_eq(row.duration_ms, 500L)
  assert_false(row.open_right_edge)
  // A 1 ms call in a 1-minute window still gets a drawable minimum width.
  let tiny : @trajectory.TrajectorySpan = {
    ..span,
    started_at_ms: 30_000L,
    ended_at_ms: Some(30_001L),
  }
  let tiny_row = @trajectory.layout_span(tiny, 0L, 60_000L, 60_000L)
  assert_true(tiny_row.width_percent >= 0.35)
}

///|
test "a running span grows to the reader's clock" {
  let span : @trajectory.TrajectorySpan = {
    id: "s",
    parent_id: None,
    session_id: "run",
    title: "main",
    depth: 0,
    kind: LlmCall,
    status: Running,
    label: "model call",
    started_at_ms: 200L,
    ended_at_ms: None,
    job_id: None,
    job_ids: [],
    sequence: None,
    tag: None,
    metadata: Map([]),
  }
  let early = @trajectory.layout_span(span, 0L, 200L, 300L)
  let later = @trajectory.layout_span(span, 0L, 200L, 600L)
  assert_true(early.open_right_edge)
  assert_true(later.width_percent > early.width_percent)
}

///|
test "an idle gap between work collapses instead of eating the frame" {
  // Two minutes of work, then a night off, then one more minute.
  let spans : Array[@trajectory.TrajectorySpan] = [
    axis_span("a", 0L, 120_000L),
    axis_span("b", 86_520_000L, 86_580_000L),
  ]
  let axis = @trajectory.time_axis(
    spans,
    0L,
    86_580_000L,
    86_580_000L,
    compress=true,
  )
  assert_eq(axis.idle_count, 1)
  // Both pieces of work keep real scale; the night is a sliver.
  assert_true(axis.length_ms < 200_000L)
  let first = @trajectory.layout_span_on(axis, spans[0], 86_580_000L)
  let second = @trajectory.layout_span_on(axis, spans[1], 86_580_000L)
  assert_true(first.width_percent > 40.0)
  assert_true(second.width_percent > 10.0)
  assert_true(second.left_percent > first.left_percent + first.width_percent)
}

///|
test "the same run at true scale is dominated by the idle night" {
  let spans : Array[@trajectory.TrajectorySpan] = [
    axis_span("a", 0L, 120_000L),
    axis_span("b", 86_520_000L, 86_580_000L),
  ]
  let axis = @trajectory.time_axis(
    spans,
    0L,
    86_580_000L,
    86_580_000L,
    compress=false,
  )
  assert_eq(axis.idle_count, 0)
  let first = @trajectory.layout_span_on(axis, spans[0], 86_580_000L)
  // 2 minutes out of 24 hours: a hairline, which is the point of the toggle.
  assert_true(first.width_percent < 1.0)
}

///|
test "overlapping work shares one stretch and no idle slot" {
  let spans : Array[@trajectory.TrajectorySpan] = [
    axis_span("a", 0L, 1_000L),
    axis_span("b", 500L, 2_000L),
    axis_span("c", 1_500L, 3_000L),
  ]
  let axis = @trajectory.time_axis(spans, 0L, 3_000L, 3_000L, compress=true)
  assert_eq(axis.idle_count, 0)
  assert_eq(axis.length_ms, 3_000L)
  let row = @trajectory.layout_span_on(axis, spans[1], 3_000L)
  assert_true((row.left_percent - 100.0 * 500.0 / 3_000.0).abs() < 1.0e-9)
}

///|
test "many short gaps stay a minority of the frame" {
  // A hundred one-second calls with a minute between them: the gaps must not
  // swallow the work.
  let spans : Array[@trajectory.TrajectorySpan] = [
    for i in 0..<100 => {
      let start = i.to_int64() * 61_000L
      axis_span("s\{i}", start, start + 1_000L)
    }
  ]
  let end = 100L * 61_000L
  let axis = @trajectory.time_axis(spans, 0L, end, end, compress=true)
  assert_eq(axis.idle_count, 99)
  let mut active = 0L
  for segment in axis.segments {
    active = active + (segment.1 - segment.0)
  }
  assert_true(axis.length_ms.to_double() <= active.to_double() * 1.25)
}

///|
test "a run envelope does not count as activity on the axis" {
  // The run span covers the whole window; the only work is two short calls a
  // day apart. Folding must still see the day as idle.
  let spans : Array[@trajectory.TrajectorySpan] = [
    { ..axis_span("run", 0L, 86_400_000L), kind: Run, depth: 0, },
    { ..axis_span("a", 0L, 1_000L), kind: ToolExec, },
    { ..axis_span("b", 86_399_000L, 86_400_000L), kind: ToolExec, },
  ]
  let axis = @trajectory.time_axis(
    spans,
    0L,
    86_400_000L,
    86_400_000L,
    compress=true,
  )
  assert_eq(axis.idle_count, 1)
  assert_true(axis.length_ms < 10_000L)
  // The run's own bar still stretches across the folded gap.
  let run_row = @trajectory.layout_span_on(axis, spans[0], 86_400_000L)
  assert_true(run_row.width_percent > 95.0)
}

///|
test "a folded axis whose gaps round to zero still folds" {
  // Two 10 ms calls a second apart: the active time is far below the 40 slots
  // the idle budget is spread over, so every gap is zero width. The mapping
  // must still be the folded one, or the second bar lands past the axis while
  // the ruler draws the segments correctly.
  let spans : Array[@trajectory.TrajectorySpan] = [
    axis_span("a", 0L, 10L),
    axis_span("b", 1_000L, 1_010L),
  ]
  let axis = @trajectory.time_axis(spans, 0L, 1_010L, 1_010L, compress=true)
  assert_eq(axis.idle_count, 1)
  assert_eq(axis.gap_ms, 0L)
  let second = @trajectory.layout_span_on(axis, spans[1], 1_010L)
  // Folded: the second call starts where the first ended, i.e. halfway.
  assert_true((second.left_percent - 50.0).abs() < 1.0e-9)
}

///|
test "the time scale picks a step a reader can read" {
  let minute = 60_000L
  let day = 86_400_000L
  assert_eq(@trajectory.tick_step_ms(minute), 15_000L)
  assert_eq(@trajectory.tick_step_ms(10 * minute), minute)
  assert_eq(@trajectory.tick_step_ms(3_600_000L), 900_000L)
  assert_eq(@trajectory.tick_step_ms(21_600_000L), 3_600_000L)
  assert_eq(@trajectory.tick_step_ms(day), 21_600_000L)
  assert_eq(@trajectory.tick_step_ms(7 * day), day)
  assert_eq(@trajectory.tick_step_ms(30 * day), 604_800_000L)
}

///|
test "the time scale marks round clock times and dates" {
  let hour = 3_600_000L
  let spans : Array[@trajectory.TrajectorySpan] = [
    axis_span("a", 21L * hour, 26L * hour),
  ]
  let axis = @trajectory.time_axis(
    spans,
    21L * hour,
    26L * hour,
    26L * hour,
    compress=false,
  )
  let ticks = @trajectory.axis_ticks(axis, 21L * hour, 26L * hour)
  // The origin plus one mark an hour for the four hours after it.
  assert_eq(ticks.length(), 6)
  assert_eq(ticks[0].at_ms, 21L * hour)
  assert_eq(ticks[1].at_ms, 22L * hour)
  assert_false(ticks[1].is_day)
  // Midnight is the one a reader navigates by.
  assert_eq(ticks[3].at_ms, 86_400_000L)
  assert_true(ticks[3].is_day)
  for index in 1..<ticks.length() {
    assert_true(ticks[index].axis_ms > ticks[index - 1].axis_ms)
  }
}

///|
test "a folded night keeps the clock where work resumed" {
  // Two minutes of work, a night off, one more minute. Every round mark falls
  // inside the night and would pile onto one slot, so the segment starts carry
  // the clock instead.
  let spans : Array[@trajectory.TrajectorySpan] = [
    axis_span("a", 0L, 120_000L),
    axis_span("b", 86_520_000L, 86_580_000L),
  ]
  let axis = @trajectory.time_axis(
    spans,
    0L,
    86_580_000L,
    86_580_000L,
    compress=true,
  )
  let ticks = @trajectory.axis_ticks(axis, 0L, 86_580_000L)
  assert_eq(ticks.length(), 2)
  assert_eq(ticks[0].at_ms, 0L)
  assert_true(ticks[0].is_day)
  assert_eq(ticks[1].at_ms, 86_520_000L)
  assert_true(ticks[1].axis_ms > ticks[0].axis_ms)
}

///|
test "axis_ticks aligns day boundaries to the caller's timezone offset" {
  let hour = 3_600_000L
  let utc_plus_8 = 8L * hour
  // 15:00Z..17:00Z crosses local midnight (16:00Z = 00:00+08:00).
  let start = 15L * hour
  let end = 17L * hour
  let axis = @trajectory.time_axis(
    [axis_span("run", start, end)],
    start,
    end,
    end,
    compress=false,
  )
  let ticks = @trajectory.axis_ticks(axis, start, end, tz_offset_ms=utc_plus_8)
  let midnight = ticks.iter().find_first(t => t.at_ms == 16L * hour)
  guard midnight is Some(tick) else { fail("missing 16:00Z local midnight") }
  assert_true(tick.is_day)
}

///|
test "axis_ticks collision culling suppresses crowded marks while keeping day markers" {
  let minute = 60_000L
  let day = 86_400_000L
  // Dense burst right before midnight, then work after midnight.
  let spans = [
    axis_span("s1", day - 30L * minute, day - 29L * minute),
    axis_span("s2", day - 10L * minute, day - 9L * minute),
    axis_span("s3", day, day + 5L * minute),
  ]
  let axis = @trajectory.time_axis(
    spans,
    day - 30L * minute,
    day + 5L * minute,
    day + 5L * minute,
    compress=false,
  )
  let culled = @trajectory.axis_ticks(
    axis,
    day - 30L * minute,
    day + 5L * minute,
    min_gap_ratio=0.1,
  )
  assert_true(culled.iter().any(t => t.is_day && t.at_ms == day))
  for i in 1..<culled.length() {
    let gap = culled[i].axis_ms - culled[i - 1].axis_ms
    assert_true(gap.to_double() / axis.length_ms.to_double() >= 0.099)
  }
}

///|
test "time_axis_window clips to trailing window and busy_duration_ms excludes idle gaps" {
  let hour = 3_600_000L
  let spans = [
    { ..axis_span("run", 0L, 5L * hour), kind: Run, },
    axis_span("early", 0L, 60_000L),
    axis_span("late", 4L * hour + 30L * 60_000L, 4L * hour + 32L * 60_000L),
  ]
  assert_eq(
    @trajectory.busy_duration_ms(spans, 0L, 5L * hour, 5L * hour),
    180_000L,
  )
  let (zoomed_axis, win_start, win_end) = @trajectory.time_axis_window(
    spans,
    0L,
    5L * hour,
    5L * hour,
    compress=false,
    window_ms=Some(hour),
  )
  assert_eq((win_start, win_end), (4L * hour, 5L * hour))
  assert_eq(zoomed_axis.length_ms, hour)
  let kept = @trajectory.spans_in_window(spans, win_start, win_end, 5L * hour)
  assert_eq(kept.map(s => s.id), ["run", "late"])
}

///|
test "to_viewer_json trims heavy metadata and repeated leaf titles while preserving parse round-trip" {
  let long_brief = "b".repeat(250)
  let trace : @trajectory.Trajectory = {
    root_session_id: "run",
    t0_ms: 0L,
    t_end_ms: 5_000L,
    live: false,
    sessions: [
      {
        session_id: "run",
        parent_session_id: None,
        title: "Main session title",
        depth: 0,
        started_at_ms: 0L,
        ended_at_ms: Some(5_000L),
      },
    ],
    spans: [
      {
        ..axis_span("run", 0L, 5_000L),
        kind: Run,
        title: "Main session title",
      },
      {
        ..axis_span("turn-1", 0L, 5_000L),
        parent_id: Some("run"),
        kind: Turn,
        depth: 1,
        title: "Main session title",
        metadata: { "prompt": Json::string(long_brief) },
      },
      {
        ..axis_span("tool-1", 100L, 1_500L),
        parent_id: Some("turn-1"),
        kind: ToolExec,
        depth: 2,
        title: "Main session title",
        metadata: {
          "arguments": Json::string("huge unused payload"),
          "text": Json::string("huge unused text"),
          "timing": Json::string("exact"),
          "brief": Json::string(long_brief),
        },
      },
    ],
    stats: {
      wall_ms: 5_000L,
      llm_ms: 0L,
      tool_ms: 1_400L,
      wait_ms: 0L,
      job_ms: 0L,
      prompt_tokens: 0L,
      completion_tokens: 0L,
      critical_path_ms: 1_400L,
      critical_path: ["run", "turn-1", "tool-1"],
      span_count: 3,
      turn_count: 1,
      session_count: 1,
    },
  }
  let encoded = trace.to_viewer_json(cursor="c1")
  let text = encoded.stringify()
  assert_false(text.contains("huge unused payload"))
  assert_false(text.contains("huge unused text"))
  guard encoded is { "cursor": "c1", "spans": Array(raw_spans), .. } else {
    fail("expected cursor and spans")
  }
  assert_true(raw_spans[1] is { "title": "Main session title", .. })
  assert_false(raw_spans[2] is { "title": _, .. })
  let decoded = @trajectory.parse_trajectory(encoded)
  assert_eq(decoded.spans[2].title, "Main session title")
  assert_eq(decoded.spans[2].metadata.get("timing"), Some(Json("exact")))
  assert_true(
    decoded.spans[2].metadata.get("brief") is Some(String(s)) &&
    s.length() == 200 &&
    s.has_suffix("…"),
  )
}

///|
test "prune_trajectory_for_initial_view, busy segment axis, and turn subtree round-trip" {
  let trace : @trajectory.Trajectory = {
    root_session_id: "run",
    t0_ms: 0L,
    t_end_ms: 600_000L,
    live: false,
    sessions: [
      {
        session_id: "run",
        parent_session_id: None,
        title: "Root",
        depth: 0,
        started_at_ms: 0L,
        ended_at_ms: Some(600_000L),
      },
      {
        session_id: "run-sr-1",
        parent_session_id: Some("run"),
        title: "Subagent",
        depth: 1,
        started_at_ms: 5_000L,
        ended_at_ms: Some(15_000L),
      },
    ],
    spans: [
      { ..axis_span("run", 0L, 600_000L), kind: Run, title: "Root", },
      {
        ..axis_span("t1", 0L, 20_000L),
        parent_id: Some("run"),
        kind: Turn,
        depth: 1,
        title: "Root",
      },
      {
        ..axis_span("t1-llm", 0L, 5_000L),
        parent_id: Some("t1"),
        kind: LlmCall,
        depth: 2,
        title: "Root",
      },
      {
        ..axis_span("t1-tool", 5_000L, 15_000L),
        parent_id: Some("t1"),
        kind: ToolExec,
        status: Failed,
        depth: 2,
        title: "Root",
      },
      {
        ..axis_span("t1-sub-turn", 6_000L, 14_000L),
        parent_id: Some("t1-tool"),
        session_id: "run-sr-1",
        kind: Turn,
        depth: 3,
        title: "Subagent",
      },
      {
        ..axis_span("t1-sub-llm", 6_000L, 10_000L),
        parent_id: Some("t1-sub-turn"),
        session_id: "run-sr-1",
        kind: LlmCall,
        depth: 4,
        title: "Subagent",
      },
      {
        ..axis_span("t2", 580_000L, 600_000L),
        parent_id: Some("run"),
        kind: Turn,
        depth: 1,
        title: "Root",
      },
      {
        ..axis_span("t2-llm", 580_000L, 590_000L),
        parent_id: Some("t2"),
        kind: LlmCall,
        depth: 2,
        title: "Root",
      },
      {
        ..axis_span("t2-wait", 590_000L, 600_000L),
        parent_id: Some("t2"),
        kind: JobWait,
        depth: 2,
        title: "Root",
      },
    ],
    stats: {
      wall_ms: 600_000L,
      llm_ms: 19_000L,
      tool_ms: 10_000L,
      wait_ms: 10_000L,
      job_ms: 0L,
      prompt_tokens: 0L,
      completion_tokens: 0L,
      critical_path_ms: 20_000L,
      critical_path: ["run", "t2", "t2-wait"],
      span_count: 9,
      turn_count: 3,
      session_count: 2,
    },
  }
  // Below threshold returns unpruned
  let (unpruned, none_summary) = @trajectory.prune_trajectory_for_initial_view(
    trace,
    now_ms=600_000L,
    min_spans=10,
  )
  assert_eq(unpruned.spans.length(), 9)
  assert_true(none_summary is None)

  let (pruned, maybe_summary) = @trajectory.prune_trajectory_for_initial_view(
    trace,
    now_ms=600_000L,
    min_spans=2,
  )
  guard maybe_summary is Some(summary) else { fail("expected lazy summary") }
  assert_eq(summary.unloaded_turns, ["t1"])
  assert_eq(summary.failed_count, 1)
  assert_eq(summary.waiting_ms, 10_000L)
  // Run + t1 + t2 + t2-llm + t2-wait stay; t1 descendants (including nested sub-turn) are pruned
  assert_eq(pruned.spans.map(s => s.id), [
    "run", "t1", "t2", "t2-llm", "t2-wait",
  ])
  // Compressed axis from busy_segments matches time_axis_window over full trace
  let (full_axis, full_s, full_e) = @trajectory.time_axis_window(
    trace.spans,
    trace.t0_ms,
    trace.t_end_ms,
    600_000L,
    compress=true,
  )
  let (seg_axis, seg_s, seg_e) = @trajectory.time_axis_from_busy_segments(
    summary.busy_segments,
    [],
    trace.t0_ms,
    trace.t_end_ms,
    600_000L,
    compress=true,
  )
  assert_eq(full_s, seg_s)
  assert_eq(full_e, seg_e)
  assert_eq(full_axis.segments, seg_axis.segments)
  assert_eq(full_axis.gaps, seg_axis.gaps)
  assert_eq(full_axis.length_ms, seg_axis.length_ms)
  assert_eq(
    @trajectory.busy_duration_ms_from_segments(
      summary.busy_segments,
      [],
      trace.t0_ms,
      trace.t_end_ms,
      600_000L,
    ),
    @trajectory.busy_duration_ms(
      trace.spans,
      trace.t0_ms,
      trace.t_end_ms,
      600_000L,
    ),
  )

  // Lazy JSON + subtree JSON round-trip cleanly
  let lazy_json = pruned.to_lazy_viewer_json(summary, cursor="c-lazy")
  let parsed_trace = @trajectory.parse_trajectory(lazy_json)
  let parsed_summary = @trajectory.parse_lazy_summary(lazy_json).unwrap()
  assert_true(parsed_trace == pruned)
  assert_true(parsed_summary == summary)

  let t1_subtree = @trajectory.extract_turn_subtree(trace, "t1").unwrap()
  assert_eq(t1_subtree.map(s => s.id), [
    "t1-llm", "t1-tool", "t1-sub-turn", "t1-sub-llm",
  ])
  let sub_json = @trajectory.turn_subtree_viewer_json(
    trace,
    "t1",
    t1_subtree,
    cursor="c-lazy",
  )
  let (parsed_tid, parsed_sub) = @trajectory.parse_turn_subtree_spans(
    sub_json,
    parsed_trace.sessions,
  ).unwrap()
  assert_eq(parsed_tid, "t1")
  assert_eq(parsed_sub.map(s => s.id), t1_subtree.map(s => s.id))
  assert_eq(parsed_sub[3].title, "Subagent")
}

///|
test "activity_of excludes milestones, jobs, and waits from tool call counts" {
  let trace : @trajectory.Trajectory = {
    root_session_id: "r",
    t0_ms: 0L,
    t_end_ms: 1_000L,
    live: false,
    sessions: [],
    spans: [
      { ..axis_span("run", 0L, 1_000L), kind: Run, },
      { ..axis_span("llm", 100L, 200L), kind: LlmCall, parent_id: Some("run"), },
      {
        ..axis_span("tool", 250L, 350L),
        kind: ToolExec,
        parent_id: Some("run"),
      },
      {
        ..axis_span("mile", 400L, 400L),
        kind: Milestone,
        parent_id: Some("run"),
      },
      {
        ..axis_span("job", 450L, 800L),
        kind: BackgroundJob,
        parent_id: Some("run"),
        status: Failed,
      },
      {
        ..axis_span("wait", 500L, 800L),
        kind: JobWait,
        parent_id: Some("run"),
      },
    ],
    stats: {
      wall_ms: 1_000L,
      llm_ms: 100L,
      tool_ms: 100L,
      wait_ms: 300L,
      job_ms: 350L,
      prompt_tokens: 0L,
      completion_tokens: 0L,
      critical_path_ms: 300L,
      critical_path: ["run", "wait"],
      span_count: 6,
      turn_count: 1,
      session_count: 1,
    },
  }
  let buckets = @trajectory.activity_of(
    trace,
    1_000L,
    buckets=10,
    compress=false,
  )
  let total_llm = buckets.fold(init=0, (acc, b) => acc + b.llm)
  let total_tool = buckets.fold(init=0, (acc, b) => acc + b.tool)
  let total_failed = buckets.fold(init=0, (acc, b) => acc + b.failed)
  assert_eq(total_llm, 1)
  assert_eq(total_tool, 1)
  assert_eq(total_failed, 1)
}

///|
test "layout_span_on clamps MinBarPercent bars inside [0, 100] and validates wire tags" {
  let axis = @trajectory.time_axis(
    [axis_span("s", 0L, 10_000L)],
    0L,
    10_000L,
    10_000L,
    compress=false,
  )
  let edge_row = @trajectory.layout_span_on(
    axis,
    axis_span("tail", 9_990L, 9_995L),
    10_000L,
  )
  assert_true(edge_row.width_percent >= 0.35)
  assert_true(edge_row.left_percent + edge_row.width_percent <= 100.0)
  assert_true(@trajectory.SpanKind::from_tag("ptc") is Some(PtcToolCall))
  assert_true(@trajectory.SpanStatus::from_tag("failed") is Some(Failed))
  assert_true(@trajectory.SpanStatus::from_tag("future_unknown") is None)
  assert_true(
    @trajectory.MilestoneTag::from_tag("turn_start") is Some(TurnStart),
  )
}

///|
test "build_turn_summary_stats terminates safely on synthetic parent_id cycles" {
  let run_span = axis_span("run", 0L, 1000L)
  let turn1 = {
    ..axis_span("turn-1", 0L, 500L),
    kind: Turn,
    parent_id: Some("run"),
  }
  let valid_llm = {
    ..axis_span("llm-1", 50L, 150L),
    kind: LlmCall,
    parent_id: Some("turn-1"),
  }
  let cyclic_a = {
    ..axis_span("cyc-a", 100L, 300L),
    kind: LlmCall,
    parent_id: Some("cyc-b"),
  }
  let cyclic_b = {
    ..axis_span("cyc-b", 100L, 400L),
    kind: ToolExec,
    parent_id: Some("cyc-a"),
  }
  let summaries = @trajectory.build_turn_summary_stats(
    [run_span, turn1, valid_llm, cyclic_a, cyclic_b],
    1000L,
  )
  assert_eq(summaries.get("turn-1").unwrap().llm_count, 1)
}
