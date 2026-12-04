///|
/// Per-turn aggregate metrics shown on hover tooltips even before a folded
/// turn's child spans are loaded from the server.
#derive(Eq)
pub(all) struct TurnSummaryStats {
  llm_count : Int32
  llm_ms : Int64
  tool_count : Int32
  tool_ms : Int64
  failed_count : Int32
  failed_ms : Int64
  wait_ms : Int64
}

///|
/// Compact run-level aggregates paired with a lazy skeleton trajectory so
/// headline cards, the idle-compressed time axis, the activity sparkline, and
/// folded-turn hover tooltips stay identical without sending all child spans.
#derive(Eq)
pub(all) struct TrajectoryLazySummary {
  unloaded_turns : Array[String]
  failed_count : Int32
  waiting_ms : Int64
  busy_segments : Array[(Int64, Int64)]
  activity_buckets : Array[ActivityBucket]
  turn_summaries : Map[String, TurnSummaryStats]
}

///|
/// Aggregate `llm`, `tool`, `failed`, and `wait` metrics for every `Run` and
/// `Turn` envelope over its descendants.
pub fn build_turn_summary_stats(
  spans : Array[TrajectorySpan],
  now_ms : Int64,
) -> Map[String, TurnSummaryStats] {
  let parent_of : Map[String, String] = Map([])
  let summaries : Map[String, TurnSummaryStats] = Map([])
  for span in spans {
    if span.parent_id is Some(parent) {
      parent_of[span.id] = parent
    }
    if span.kind is (Run | Turn) {
      summaries[span.id] = {
        llm_count: 0,
        llm_ms: 0L,
        tool_count: 0,
        tool_ms: 0L,
        failed_count: 0,
        failed_ms: 0L,
        wait_ms: 0L,
      }
    }
  }
  for span in spans {
    if span.kind is (Run | Turn) {
      continue
    }
    let dur = span.duration_ms(now_ms)
    let is_llm = span.kind is LlmCall
    let is_tool = span.kind is (ToolExec | WorkflowScript | PtcToolCall)
    let is_wait = span.kind is (BackgroundJob | JobWait)
    let is_failed = span.status is Failed
    let mut current = span.parent_id
    let seen : Map[String, Bool] = Map([(span.id, true)])
    while current is Some(ancestor_id) {
      if seen.get(ancestor_id) is Some(_) {
        break
      }
      seen[ancestor_id] = true
      if summaries.get(ancestor_id) is Some(cur) {
        summaries[ancestor_id] = {
          llm_count: if is_llm {
            cur.llm_count + 1
          } else {
            cur.llm_count
          },
          llm_ms: if is_llm {
            cur.llm_ms + dur
          } else {
            cur.llm_ms
          },
          tool_count: if is_tool {
            cur.tool_count + 1
          } else {
            cur.tool_count
          },
          tool_ms: if is_tool {
            cur.tool_ms + dur
          } else {
            cur.tool_ms
          },
          failed_count: if is_failed {
            cur.failed_count + 1
          } else {
            cur.failed_count
          },
          failed_ms: if is_failed {
            cur.failed_ms + dur
          } else {
            cur.failed_ms
          },
          wait_ms: if is_wait {
            cur.wait_ms + dur
          } else {
            cur.wait_ms
          },
        }
      }
      current = parent_of.get(ancestor_id)
    }
  }
  summaries
}

///|
/// Merged wall-clock waiting time across closed background jobs and job waits.
pub fn waiting_duration_ms(spans : Array[TrajectorySpan]) -> Int64 {
  let intervals : Array[(Int64, Int64)] = []
  for span in spans {
    if span.ended_at_ms is Some(end) &&
      (span.kind is BackgroundJob || span.kind is JobWait) &&
      end > span.started_at_ms {
      intervals.push((span.started_at_ms, end))
    }
  }
  intervals.sort_by((a, b) => a.0.compare(b.0))
  let mut total = 0L
  let mut open = false
  let mut open_start = 0L
  let mut open_end = 0L
  for interval in intervals {
    if open && interval.0 <= open_end {
      if interval.1 > open_end {
        open_end = interval.1
      }
    } else {
      if open {
        total = total + (open_end - open_start)
      }
      open_start = interval.0
      open_end = interval.1
      open = true
    }
  }
  if open {
    total = total + (open_end - open_start)
  }
  total
}

///|
/// Return the `Turn` span ids folded by default on initial load: every turn
/// except the latest turn and its ancestor envelopes.
pub fn default_collapsed_turn_ids(trace : Trajectory) -> Array[String] {
  let turns : Array[String] = []
  let parent_of : Map[String, String] = Map([])
  for span in trace.spans {
    if span.parent_id is Some(parent) {
      parent_of[span.id] = parent
    }
    if span.kind is Turn {
      turns.push(span.id)
    }
  }
  if turns.length() <= 1 {
    return []
  }
  let keep_open : Map[String, Bool] = Map([])
  let mut current : String? = Some(turns[turns.length() - 1])
  while current is Some(id) {
    if keep_open.get(id) is Some(_) {
      break
    }
    keep_open[id] = true
    current = parent_of.get(id)
  }
  turns.filter(id => keep_open.get(id) is None)
}

///|
/// Prune earlier collapsed turns' descendants from a large multi-turn trace
/// while precomputing `TrajectoryLazySummary` over the full trace. Small traces
/// (`spans.length() <= min_spans` or single-turn traces) are returned unpruned
/// with `None`.
pub fn prune_trajectory_for_initial_view(
  trace : Trajectory,
  now_ms~ : Int64,
  extra_expanded~ : Array[String] = [],
  min_spans~ : Int32 = 400,
) -> (Trajectory, TrajectoryLazySummary?) {
  if trace.spans.length() <= min_spans {
    return (trace, None)
  }
  let expanded_set : Map[String, Bool] = Map([])
  for id in extra_expanded {
    expanded_set[id] = true
  }
  let folded_turns = default_collapsed_turn_ids(trace).filter(id => {
    expanded_set.get(id) is None
  })
  if folded_turns.is_empty() {
    return (trace, None)
  }
  let folded_set : Map[String, Bool] = Map([])
  for id in folded_turns {
    folded_set[id] = true
  }
  let parent_of : Map[String, String] = Map([])
  for span in trace.spans {
    if span.parent_id is Some(parent) {
      parent_of[span.id] = parent
    }
  }
  // Map each span id to the outermost folded turn under which it sits, if any.
  let owner_memo : Map[String, String?] = Map([])
  fn pruned_owner(span_id : String) -> String? {
    match owner_memo.get(span_id) {
      Some(cached) => return cached
      None => ()
    }
    // Walk ancestors without recursing unboundedly on synthetic cycles.
    let seen : Map[String, Bool] = Map([])
    let mut cur : String? = parent_of.get(span_id)
    let mut found : String? = None
    while cur is Some(ancestor) {
      if seen.get(ancestor) is Some(_) {
        break
      }
      seen[ancestor] = true
      if folded_set.get(ancestor) is Some(_) {
        found = Some(ancestor)
        break
      }
      if owner_memo.get(ancestor) is Some(known) {
        found = known
        break
      }
      cur = parent_of.get(ancestor)
    }
    owner_memo[span_id] = found
    found
  }

  let turn_has_children : Map[String, Bool] = Map([])
  let pruned_spans : Array[TrajectorySpan] = []
  for span in trace.spans {
    match pruned_owner(span.id) {
      Some(turn_id) => turn_has_children[turn_id] = true
      None => pruned_spans.push(span)
    }
  }
  let unloaded_turns = folded_turns.filter(id => {
    pruned_owner(id) is None && turn_has_children.get(id) is Some(_)
  })
  if unloaded_turns.is_empty() || pruned_spans.length() == trace.spans.length() {
    return (trace, None)
  }
  let mut failed_count = 0
  for span in trace.spans {
    if span.status is Failed {
      failed_count += 1
    }
  }
  let axis = time_axis(
    trace.spans,
    trace.t0_ms,
    trace.t_end_ms,
    now_ms,
    compress=true,
  )
  let summary : TrajectoryLazySummary = {
    unloaded_turns,
    failed_count,
    waiting_ms: waiting_duration_ms(trace.spans),
    busy_segments: axis.segments,
    activity_buckets: activity_on(axis, trace, buckets=60),
    turn_summaries: build_turn_summary_stats(trace.spans, now_ms),
  }
  ({ ..trace, spans: pruned_spans, }, Some(summary))
}

///|
/// Extract all descendants of `turn_id` in tree pre-order. Returns `None` when
/// `turn_id` does not appear in `trace.spans`.
pub fn extract_turn_subtree(
  trace : Trajectory,
  turn_id : String,
) -> Array[TrajectorySpan]? {
  let mut found_turn = false
  let in_subtree : Map[String, Bool] = Map([])
  let out : Array[TrajectorySpan] = []
  for span in trace.spans {
    if span.id == turn_id {
      found_turn = true
      continue
    }
    match span.parent_id {
      Some(parent) if parent == turn_id || in_subtree.get(parent) is Some(_) => {
        in_subtree[span.id] = true
        out.push(span)
      }
      _ => ()
    }
  }
  if found_turn {
    Some(out)
  } else {
    None
  }
}
