// The trajectory page: one run's whole timeline — every turn of every session
// it spawned, aligned to one clock — drawn as a waterfall.
//
// Everything here is presentation over `@trajectory`: the aggregation (which
// span hangs under which, what is still open) is decided server-side and
// tested headlessly there. This file only answers "how wide is that bar".

///|
/// How many spans of the run failed, which is what the filter's label counts.
fn count_failures(trace : @trajectory.Trajectory) -> Int32 {
  let mut count = 0
  for span in trace.spans {
    if span.status is Failed {
      count += 1
    }
  }
  count
}

///|
/// The rows a filter cut keeps: every matching row plus the ancestor rows
/// that place it, so a child never hangs off a hidden parent.
///
/// The ancestor walk stops at a row already kept, which keeps the work linear
/// in the tree instead of the tree times its depth.
fn keep_rows_with_ancestors(
  all : Array[@trajectory.WaterfallRow],
  visible : Array[@trajectory.WaterfallRow],
  predicate : (@trajectory.WaterfallRow) -> Bool,
) -> Array[@trajectory.WaterfallRow] {
  let parent_of : Map[String, String] = Map([])
  for row in all {
    if row.span.parent_id is Some(parent) {
      parent_of[row.span.id] = parent
    }
  }
  let keep : Map[String, Bool] = Map([])
  for row in all {
    if !predicate(row) {
      continue
    }
    keep[row.span.id] = true
    let mut current = row.span.parent_id
    while current is Some(id) {
      if keep.get(id) is Some(_) {
        break
      }
      keep[id] = true
      current = parent_of.get(id)
    }
  }
  visible.filter(row => keep.get(row.span.id) is Some(_))
}

///|
const KeyStepMinToolMs : Int64 = 1_000L

///|
/// Whether a step carries high signal by default: structural envelopes, scripts,
/// background waits/jobs, slow (>=1s) tool calls, key milestones, retries,
/// critical path steps, and any non-succeeded status. Routine model calls,
/// sub-second tool glue, and runtime notices are tucked under `All steps`.
fn is_key_step(
  row : @trajectory.WaterfallRow,
  critical_set : Map[String, Bool],
  focused_span : String?,
) -> Bool {
  let span = row.span
  if span.kind is (Run | Turn | WorkflowScript | BackgroundJob | JobWait) {
    return true
  }
  if !(span.status is Succeeded) ||
    critical_set.get(span.id) is Some(_) ||
    focused_span == Some(span.id) {
    return true
  }
  if span.metadata.get("stream_retries") is Some(Number(n, ..)) && n > 0.0 {
    return true
  }
  if span.metadata.get("unwaited") is Some(True) {
    return true
  }
  match span.kind {
    Milestone => span.tag is Some(Steer | Compaction | ContextYield)
    ToolExec | PtcToolCall => row.duration_ms >= KeyStepMinToolMs
    LlmCall => false
    Run | Turn | WorkflowScript | BackgroundJob | JobWait => true
  }
}

///|
fn filter_trajectory_rows(
  all_rows : Array[@trajectory.WaterfallRow],
  visible : Array[@trajectory.WaterfallRow],
  critical_set : Map[String, Bool],
  failed_only : Bool,
  key_steps : Bool,
  hidden_kinds : Array[String],
  focused_span : String?,
) -> Array[@trajectory.WaterfallRow] {
  if !failed_only && !key_steps && hidden_kinds.is_empty() {
    return visible
  }
  let hidden_set : Map[String, Bool] = Map([])
  for kind in hidden_kinds {
    hidden_set[kind] = true
  }
  let base = if failed_only || key_steps {
    keep_rows_with_ancestors(all_rows, visible, row => {
      let span = row.span
      if hidden_set.get(span.kind.tag()) is Some(_) {
        return false
      }
      if failed_only {
        return span.status is Failed
      }
      is_key_step(row, critical_set, focused_span)
    })
  } else {
    visible
  }
  if hidden_set.is_empty() {
    base
  } else {
    // Muting a kind in the legend must hide all spans of that kind directly
    // instead of pulling them back as ancestors of unmuted children.
    base.filter(row => hidden_set.get(row.span.kind.tag()) is None)
  }
}

///|
/// Find the span to highlight for `#t=<root>&job=<id>[&start=<ms>]`, preferring
/// the job's own `BackgroundJob` span closest to `start_hint` and falling back
/// to a `JobWait` or start span naming it.
fn find_job_focus_span(
  trace : @trajectory.Trajectory,
  job_id : String,
  start_hint? : Int64,
) -> @trajectory.TrajectorySpan? {
  fn has_job(span : @trajectory.TrajectorySpan) -> Bool {
    span.job_id == Some(job_id) || span.job_ids.contains(job_id)
  }

  fn pick_best(
    candidates : Array[@trajectory.TrajectorySpan],
  ) -> @trajectory.TrajectorySpan? {
    match start_hint {
      None => candidates.get(0)
      Some(target) => {
        let mut best : @trajectory.TrajectorySpan? = None
        let mut best_dist = 0L
        for span in candidates {
          let dist = (span.started_at_ms - target).abs()
          if best is None || dist < best_dist {
            best = Some(span)
            best_dist = dist
          }
        }
        best
      }
    }
  }

  let bg : Array[@trajectory.TrajectorySpan] = []
  let others : Array[@trajectory.TrajectorySpan] = []
  for span in trace.spans {
    if has_job(span) {
      if span.kind is BackgroundJob {
        bg.push(span)
      } else {
        others.push(span)
      }
    }
  }
  match pick_best(bg) {
    Some(span) => Some(span)
    None => pick_best(others)
  }
}

///|
/// Unfold every collapsed ancestor of `target_id` so deep-linked rows are visible.
fn unfold_span_ancestors(
  trace : @trajectory.Trajectory,
  collapsed : Array[String],
  target_id : String,
) -> Array[String] {
  if collapsed.is_empty() {
    return collapsed
  }
  let parent_of : Map[String, String] = Map([])
  for span in trace.spans {
    if span.parent_id is Some(parent) {
      parent_of[span.id] = parent
    }
  }
  let reveal : Map[String, Bool] = Map([])
  let mut current = parent_of.get(target_id)
  while current is Some(id) {
    if reveal.get(id) is Some(_) {
      break
    }
    reveal[id] = true
    current = parent_of.get(id)
  }
  collapsed.filter(id => reveal.get(id) is None)
}

///|
/// Drop any collapsed ancestor of a failed span so "Failures only" never
/// hides a failed step under a folded turn.
fn unfold_failed_ancestors(
  trace : @trajectory.Trajectory,
  collapsed : Array[String],
) -> Array[String] {
  if collapsed.is_empty() {
    return collapsed
  }
  let parent_of : Map[String, String] = Map([])
  for span in trace.spans {
    if span.parent_id is Some(parent) {
      parent_of[span.id] = parent
    }
  }
  let reveal : Map[String, Bool] = Map([])
  for span in trace.spans {
    if !(span.status is Failed) {
      continue
    }
    let mut current = span.parent_id
    while current is Some(id) {
      if reveal.get(id) is Some(_) {
        break
      }
      reveal[id] = true
      current = parent_of.get(id)
    }
  }
  collapsed.filter(id => reveal.get(id) is None)
}

///|
const WaterfallRowHeightPx : Int32 = 32

///|
const WaterfallVirtualThreshold : Int32 = 120

///|
const WaterfallVirtualOverscan : Int32 = 16

///|
const AutoCollapseSpanThreshold : Int32 = 20

///|

///|
/// Collect span IDs at `depth >= 2` that act as containers (have children) in
/// `spans`, preserving first-seen order without duplicates. Folding these by
/// default keeps an expanded root `Turn` showing only its immediate next-level
/// task tree until the user drills into a nested script or sub-agent subtree.
fn nested_container_ids_in_spans(
  spans : Array[@trajectory.TrajectorySpan],
) -> Array[String] {
  let has_children : Map[String, Bool] = Map([])
  for span in spans {
    if span.parent_id is Some(parent) {
      has_children[parent] = true
    }
  }
  let ids : Array[String] = []
  let seen : Map[String, Bool] = Map([])
  for span in spans {
    if span.depth >= 2 &&
      has_children.get(span.id) is Some(true) &&
      seen.get(span.id) is None {
      seen[span.id] = true
      ids.push(span.id)
    }
  }
  ids
}

///|
/// Default collapsed span IDs when folding a multi-turn or deep trace back to
/// its initial summary: earlier root turns plus (when large) nested
/// `depth >= 2` containers so each open `Turn` starts with only its direct
/// child tier expanded.
fn default_fold_ids(trace : @trajectory.Trajectory) -> Array[String] {
  let turns = @trajectory.default_collapsed_turn_ids(trace)
  if trace.spans.length() <= AutoCollapseSpanThreshold &&
    trace.stats.span_count <= AutoCollapseSpanThreshold {
    return turns
  }
  let folded = turns.copy()
  let seen : Map[String, Bool] = Map([])
  for id in folded {
    seen[id] = true
  }
  for id in nested_container_ids_in_spans(trace.spans) {
    if seen.get(id) is None {
      seen[id] = true
      folded.push(id)
    }
  }
  folded
}

///|
/// Whether `collapsed` matches the default-folded set (every earlier root turn
/// in a multi-turn trace stays folded; nested `depth >= 2` subtrees may also
/// be collapsed).
fn is_default_folded(
  trace : @trajectory.Trajectory,
  collapsed : Array[String],
) -> Bool {
  let expected = @trajectory.default_collapsed_turn_ids(trace)
  if expected.is_empty() {
    return false
  }
  let actual : Map[String, Bool] = Map([])
  for id in collapsed {
    actual[id] = true
  }
  for id in expected {
    if actual.get(id) is None {
      return false
    }
  }
  true
}

///|
/// Fold early completed turns and nested `depth >= 2` containers on initial
/// load so a newly opened trace displays only the latest `Turn`'s immediate
/// child task tree, while leaving tiny (<20 span) fixtures open.
fn auto_collapsed_turns(trace : @trajectory.Trajectory) -> Array[String] {
  if trace.spans.length() <= AutoCollapseSpanThreshold &&
    trace.stats.span_count <= AutoCollapseSpanThreshold {
    return []
  }
  default_fold_ids(trace)
}

///|
fn virtual_window(
  total : Int32,
  scroll_top : Int32,
  viewport_h : Int32,
) -> (Int32, Int32) {
  if total <= WaterfallVirtualThreshold {
    return (0, total)
  }
  let height = if viewport_h > 0 { viewport_h } else { 900 }
  let max_top = total * WaterfallRowHeightPx - height
  let top = if scroll_top <= 0 || max_top <= 0 {
    0
  } else if scroll_top > max_top {
    max_top
  } else {
    scroll_top
  }
  let raw_start = top / WaterfallRowHeightPx - WaterfallVirtualOverscan
  let start = if raw_start > 0 { raw_start } else { 0 }
  let raw_end = (top + height) / WaterfallRowHeightPx +
    1 +
    WaterfallVirtualOverscan
  let end = if raw_end < total { raw_end } else { total }
  (start, end)
}

///|
fn visible_trajectory_rows(
  trace : @trajectory.Trajectory,
  collapsed : Array[String],
  failed_only : Bool,
  key_steps : Bool,
  hidden_kinds : Array[String],
  window_ms : Int64?,
  focused_span : String?,
) -> Array[@trajectory.WaterfallRow] {
  let now_ms = if trace.live { browser_now_ms() } else { trace.t_end_ms }
  let (axis, win_start, win_end) = @trajectory.time_axis_window(
    trace.spans,
    trace.t0_ms,
    trace.t_end_ms,
    now_ms,
    compress=true,
    window_ms~,
  )
  let windowed = {
    ..trace,
    spans: @trajectory.spans_in_window(trace.spans, win_start, win_end, now_ms),
  }
  let all_rows = @trajectory.layout_trajectory_on(axis, windowed, now_ms)
  let visible = visible_rows(all_rows, collapsed)
  let critical_set : Map[String, Bool] = Map([])
  for id in trace.stats.critical_path {
    critical_set[id] = true
  }
  filter_trajectory_rows(
    all_rows, visible, critical_set, failed_only, key_steps, hidden_kinds, focused_span,
  )
}

///|
fn find_span_row_index(
  trace : @trajectory.Trajectory,
  collapsed : Array[String],
  failed_only : Bool,
  key_steps : Bool,
  hidden_kinds : Array[String],
  window_ms : Int64?,
  focused_span : String?,
  span_id : String,
) -> Int32? {
  let rows = visible_trajectory_rows(
    trace, collapsed, failed_only, key_steps, hidden_kinds, window_ms, focused_span,
  )
  for i in 0..<rows.length() {
    if rows[i].span.id == span_id {
      return Some(i)
    }
  }
  None
}

///|
fn median_turn_ms(
  spans : Array[@trajectory.TrajectorySpan],
  now_ms : Int64,
) -> Int64? {
  let durations : Array[Int64] = []
  for span in spans {
    if span.kind is Turn {
      durations.push(span.duration_ms(now_ms))
    }
  }
  if durations.is_empty() {
    return None
  }
  durations.sort()
  let n = durations.length()
  if n % 2 == 1 {
    Some(durations[n / 2])
  } else {
    Some((durations[n / 2 - 1] + durations[n / 2]) / 2L)
  }
}

///|
priv struct TrajectoryLayoutCache {
  axis : @trajectory.TimeAxis
  win_start : Int64
  win_end : Int64
  ticks : Array[@trajectory.AxisTick]
  tick_step : Int64
  tz_label : String
  wall : Int64
  busy : Int64
  median_turn : Int64?
  failures : Int32
  waiting : Int64
  end_percent : Double
  activity_buckets : Array[@trajectory.ActivityBucket]
  rows : Array[@trajectory.WaterfallRow]
  children_of : Map[String, Array[@trajectory.WaterfallRow]]
  turn_summaries : Map[String, @trajectory.TurnSummaryStats]
  critical_set : Map[String, Bool]
  collapsed_set : Map[String, Bool]
  unloaded_set : Map[String, Bool]
  has_multiple_turns : Bool
  default_folded : Bool
  lane_roles : Map[String, LaneBadge]
}

///|
impl Eq for TrajectoryLayoutCache with fn equal(self, other) {
  self.wall == other.wall &&
  self.busy == other.busy &&
  self.win_start == other.win_start &&
  self.win_end == other.win_end &&
  self.failures == other.failures &&
  self.waiting == other.waiting &&
  self.axis.length_ms == other.axis.length_ms &&
  self.axis.idle_count == other.axis.idle_count &&
  self.rows.length() == other.rows.length() &&
  self.collapsed_set == other.collapsed_set &&
  self.unloaded_set == other.unloaded_set &&
  self.has_multiple_turns == other.has_multiple_turns &&
  self.default_folded == other.default_folded
}

///|
fn build_trajectory_cache(
  model : Model,
  trace : @trajectory.Trajectory,
) -> TrajectoryLayoutCache {
  let now_ms = if trace.live { browser_now_ms() } else { trace.t_end_ms }
  let wall = if trace.live {
    (now_ms - trace.t0_ms).max(0L)
  } else {
    trace.stats.wall_ms
  }
  let use_lazy = match model.trajectory_lazy_summary {
    Some(_) => !model.trajectory_unloaded_turns.is_empty()
    None => false
  }
  let busy = match model.trajectory_lazy_summary {
    Some(summary) if use_lazy =>
      @trajectory.busy_duration_ms_from_segments(
        summary.busy_segments,
        trace.spans,
        trace.t0_ms,
        trace.t_end_ms,
        now_ms,
      )
    _ =>
      @trajectory.busy_duration_ms(
        trace.spans,
        trace.t0_ms,
        trace.t_end_ms,
        now_ms,
      )
  }
  let (axis, win_start, win_end) = match model.trajectory_lazy_summary {
    Some(summary) if use_lazy =>
      @trajectory.time_axis_from_busy_segments(
        summary.busy_segments,
        trace.spans,
        trace.t0_ms,
        trace.t_end_ms,
        now_ms,
        compress=model.trajectory_compact,
        window_ms=model.trajectory_window_ms,
      )
    _ =>
      @trajectory.time_axis_window(
        trace.spans,
        trace.t0_ms,
        trace.t_end_ms,
        now_ms,
        compress=model.trajectory_compact,
        window_ms=model.trajectory_window_ms,
      )
  }
  let windowed = {
    ..trace,
    spans: @trajectory.spans_in_window(trace.spans, win_start, win_end, now_ms),
  }
  let all_rows = @trajectory.layout_trajectory_on(axis, windowed, now_ms)
  let visible = visible_rows(all_rows, model.trajectory_collapsed)
  let failures = match model.trajectory_lazy_summary {
    Some(summary) if use_lazy => summary.failed_count
    _ => count_failures(trace)
  }
  let waiting = match model.trajectory_lazy_summary {
    Some(summary) if use_lazy => summary.waiting_ms
    _ => @trajectory.waiting_duration_ms(trace.spans)
  }
  let activity_buckets = match model.trajectory_lazy_summary {
    Some(summary) if use_lazy &&
      model.trajectory_compact &&
      model.trajectory_window_ms is None &&
      !summary.activity_buckets.is_empty() => summary.activity_buckets
    _ => @trajectory.activity_on(axis, windowed, buckets=60)
  }
  let critical_set : Map[String, Bool] = Map([])
  for id in trace.stats.critical_path {
    critical_set[id] = true
  }
  let rows = filter_trajectory_rows(
    all_rows,
    visible,
    critical_set,
    model.trajectory_failed_only,
    model.trajectory_key_steps,
    model.trajectory_hidden_kinds,
    model.trajectory_focus_span,
  )
  let tz_offset_ms = local_tz_offset_ms(win_start.to_double()).to_int64()
  let tz_label = local_tz_label(win_start.to_double())
  let ticks = @trajectory.axis_ticks(
    axis,
    win_start,
    win_end,
    tz_offset_ms~,
    min_gap_ratio=0.11,
  )
  let tick_step = @trajectory.tick_step_ms(
    if win_end > win_start {
      win_end - win_start
    } else {
      0L
    },
  )
  let lane_roles : Map[String, LaneBadge] = Map([])
  for session in trace.sessions {
    lane_roles[session.session_id] = {
      role: match session.parent_session_id {
        Some(_) => Sub
        None => Main
      },
      title: match session.parent_session_id {
        Some(parent) => "sub-agent \{session.session_id}, spawned by \{parent}"
        None => "main session \{session.session_id}"
      },
    }
  }
  let collapsed_set : Map[String, Bool] = Map([])
  for id in model.trajectory_collapsed {
    collapsed_set[id] = true
  }
  let unloaded_set : Map[String, Bool] = Map([])
  for id in model.trajectory_unloaded_turns {
    unloaded_set[id] = true
  }
  let expected_default = @trajectory.default_collapsed_turn_ids(trace)
  let has_multiple_turns = !expected_default.is_empty() ||
    !unloaded_set.is_empty()
  let mut default_folded = has_multiple_turns && !model.trajectory_failed_only
  if default_folded {
    for id in expected_default {
      if collapsed_set.get(id) is None {
        default_folded = false
        break
      }
    }
  }
  let turn_summaries = @trajectory.build_turn_summary_stats(trace.spans, now_ms)
  if model.trajectory_lazy_summary is Some(summary) && use_lazy {
    for id, item in summary.turn_summaries {
      turn_summaries[id] = item
    }
  }
  let end_percent = if rows.is_empty() {
    100.0
  } else {
    let mut right = 0.0
    for row in rows {
      let r = row.left_percent + row.width_percent
      if r > right {
        right = r
      }
    }
    if right > 100.0 {
      100.0
    } else {
      right
    }
  }
  {
    axis,
    win_start,
    win_end,
    ticks,
    tick_step,
    tz_label,
    wall,
    busy,
    median_turn: median_turn_ms(trace.spans, now_ms),
    failures,
    waiting,
    end_percent,
    activity_buckets,
    rows,
    children_of: span_children_map(all_rows),
    turn_summaries,
    critical_set,
    collapsed_set,
    unloaded_set,
    has_multiple_turns,
    default_folded,
    lane_roles,
  }
}

///|
fn with_trajectory_cache(model : Model) -> Model {
  let trajectory_cache = match model.trajectory {
    Some(trace) => Some(build_trajectory_cache(model, trace))
    None => None
  }
  { ..model, trajectory_cache, }
}

///|
/// Render the whole trace: header, totals, legend, and the waterfall rows.
fn trajectory_pane(
  emit : @cmd.Emit[Msg],
  model : Model,
  trace : @trajectory.Trajectory,
) -> @html.Html {
  let cache = match model.trajectory_cache {
    Some(cached) => cached
    None => build_trajectory_cache(model, trace)
  }
  let wall = cache.wall
  let axis = cache.axis
  let rows = cache.rows
  let failures = cache.failures
  let ticks = cache.ticks
  let tick_step = cache.tick_step
  let tz_label = cache.tz_label
  let lane_roles = cache.lane_roles
  let lane_seen : Map[String, Bool] = Map([])
  let children_of = cache.children_of
  // Rows are built as an array so the grid overlay can be appended once after
  // them, instead of being repeated in every row.
  let body_rows : Array[@html.Html] = []
  // Job keys whose log this pane has already placed: the same job can appear
  // on more than one row, and its log belongs under one of them.
  let log_drawn : Array[String] = []
  let total_rows = rows.length()
  let (v_start, v_end) = virtual_window(
    total_rows,
    model.trajectory_scroll_top,
    model.trajectory_viewport_h,
  )
  for i in 0..<v_start {
    let span = rows[i].span
    lane_seen[span.session_id] = true
  }
  let virtualized = total_rows > WaterfallVirtualThreshold
  if virtualized {
    body_rows.push(
      @html.div(
        class="waterfall-spacer",
        style=["height: \{v_start * WaterfallRowHeightPx}px"],
      ) <| "",
    )
  }
  let desktop_jobs = desktop_jobs_available()
  for i in v_start..<v_end {
    let row = rows[i]
    let first_of_lane = lane_seen.get(row.span.session_id) is None
    lane_seen[row.span.session_id] = true
    // Offer job jump (in Desktop) or `.out` toggles (in CLI inspect) for every
    // background job referenced by this span.
    let job_toggles : Array[JobToggle] = [
      for key in span_job_keys(row.span) if desktop_jobs ||
      job_log_available(model, key) => {
        {
          key,
          open: !desktop_jobs && model.trajectory_job_open.contains(key),
          unavailable: desktop_jobs &&
          model.trajectory_missing_desktop_jobs.contains(key),
        }
      }
    ]
    let lane_role = lane_roles.get(row.span.session_id)
    let is_sub_lane = match lane_role {
      Some(b) => b.role is Sub
      None => false
    }
    let is_unloaded = cache.unloaded_set.get(row.span.id) is Some(_)
    let is_loading_turn = model.trajectory_loading_turns.contains(row.span.id)
    body_rows.push(
      waterfall_row(
        emit,
        row,
        collapsible=children_of.get(row.span.id) is Some(_) || is_unloaded,
        collapsed=cache.collapsed_set.get(row.span.id) is Some(_) || is_unloaded,
        loading_turn=is_loading_turn,
        on_critical=cache.critical_set.get(row.span.id) is Some(_),
        children=children_of.get(row.span.id).unwrap_or([]),
        badge?=if first_of_lane { lane_role } else { None },
        is_sub_lane~,
        show_caption_title=row.span.kind is Run ||
          (row.span.kind is Turn && trace.sessions.length() > 1),
        turn_summary?=cache.turn_summaries.get(row.span.id),
        focused=model.trajectory_focus_span == Some(row.span.id),
        even=i % 2 == 1,
        desktop_jobs~,
        job_toggles~,
      ),
    )
    // A job's log opens under the first row that named it, indented to that
    // row's label so the two read as one block. A run often names the same job
    // twice (its own span, and the wait that blocked on it); showing the log
    // under both would print it twice.
    if !desktop_jobs {
      for toggle in job_toggles {
        if toggle.open && !log_drawn.contains(toggle.key) {
          log_drawn.push(toggle.key)
          body_rows.push(job_log_block(emit, model, row.span, toggle.key))
        }
      }
    }
  }
  if virtualized {
    body_rows.push(
      @html.div(
        class="waterfall-spacer",
        style=["height: \{(total_rows - v_end) * WaterfallRowHeightPx}px"],
      ) <| "",
    )
  }
  @html.div(class="session-view trajectory-view") <| [
    trajectory_header(model, trace),
    if model.standalone && trace.live {
      @html.div(class="snapshot-banner") <| "Static snapshot of a live run · Re-open from Desktop (or use inspect --watch) for newer progress."
    } else {
      @html.nothing
    },
    trajectory_stats(
      trace,
      wall,
      cache.busy,
      cache.median_turn,
      cache.waiting,
      failures,
    ),
    trajectory_activity(
      cache.activity_buckets,
      axis,
      cache.win_start,
      cache.win_end,
      ticks,
      compact=model.trajectory_compact,
      tz_label~,
    ),
    @html.div(class="sticky-toolbar") <| [
      @html.div(class="mode-row") <| [
        @html.div(class="mode-cluster") <| [
          @html.button(
            class=class_with("mode-button", "active", cache.default_folded),
            disabled=!cache.has_multiple_turns,
            title=if !cache.has_multiple_turns {
              "Single turn run"
            } else if cache.default_folded {
              "Only latest turn is open · click to unfold all turns"
            } else {
              "Earlier turns open · click to fold to latest turn"
            },
            on_click=emit(ToggleTrajectoryFold),
          ) <| (if cache.default_folded {
            "Turns folded"
          } else {
            "Turns unfolded"
          }),
          @html.button(
            class=class_with(
              "mode-button",
              "active",
              model.trajectory_key_steps,
            ),
            title=if model.trajectory_key_steps {
              "Hiding routine model calls, fast (<1s) tools, and notices · click to show all steps"
            } else {
              "Showing all steps · click to show key steps only"
            },
            on_click=emit(ToggleTrajectoryKeySteps),
          ) <| (if model.trajectory_key_steps {
            "Key steps"
          } else {
            "All steps"
          }),
          // Default to folded idle gaps; allow switching to linear scale locally.
          @html.button(
            class=class_with("mode-button", "active", model.trajectory_compact),
            title=if model.trajectory_compact {
              "Show idle time at true scale"
            } else {
              "Collapse the idle stretches between work"
            },
            on_click=emit(ToggleTrajectoryAxis),
          ) <| (if model.trajectory_compact {
            "Idle folded"
          } else {
            "Idle at scale"
          }),
          @html.button(
            class=class_with(
              "mode-button",
              "active",
              model.trajectory_failed_only,
            ),
            title=if model.trajectory_failed_only {
              "Show every step again"
            } else {
              "Keep only the failed steps and the rows that place them"
            },
            on_click=emit(ToggleTrajectoryFailures),
          ) <| (if failures == 0 {
            "Failures · none"
          } else if model.trajectory_failed_only {
            "Failures only · \{failures}"
          } else {
            "Failures · \{failures}"
          }),
        ],
        @html.div(class="mode-cluster") <| [
          trajectory_zoom_group(emit, model.trajectory_window_ms),
          @html.div(class="trajectory-totals") <| axis_note(
            model.trajectory_compact,
            wall,
          ),
        ],
      ],
      trajectory_legend(emit, model.trajectory_hidden_kinds),
    ],
    if rows.is_empty() {
      @html.div(class="placeholder trajectory-placeholder") <| (if model.trajectory_failed_only {
        "no failed steps in this run"
      } else {
        "no steps match the active filters"
      })
    } else {
      let wf_class = if total_rows > WaterfallVirtualThreshold {
        "waterfall waterfall-virtual"
      } else {
        "waterfall"
      }
      @html.div(class=wf_class) <| [
        trajectory_scale(
          ticks,
          axis,
          tick_step,
          tz_label,
          cache.win_start,
          cache.win_end,
        ),
        @html.div(class="waterfall-body") <| [
          ..body_rows,
          trajectory_grid(ticks, axis, cache.end_percent),
        ],
      ]
    },
  ]
}

///|
fn trajectory_header(
  model : Model,
  trace : @trajectory.Trajectory,
) -> @html.Html {
  let live_note = if trace.live { " · live" } else { "" }
  let root = match model.trajectory_root {
    Some(root) => root
    None => trace.root_session_id
  }
  @html.header(class="header-strip") <| [
    @html.div(class="header-id") <| "run \{root}",
    @html.div(class="header-meta") <| "\{trace.sessions.length()} session(s) · \{trace.stats.turn_count} turn(s) · \{trace.stats.span_count} span(s)\{live_note}",
  ]
}

///|

///|
fn trajectory_zoom_group(emit : @cmd.Emit[Msg], current : Int64?) -> @html.Html {
  let options : Array[(String, Int64?, String)] = [
    ("Fit", None, "Fit the entire run"),
    ("3h", Some(10_800_000L), "Focus on the last 3 hours"),
    ("1h", Some(3_600_000L), "Focus on the last 1 hour"),
    ("15m", Some(900_000L), "Focus on the last 15 minutes"),
  ]
  @html.div(class="zoom-group") <| [
    for entry in options => {
      let (label, value, tip) = entry
      @html.button(
        class=class_with("zoom-button", "active", current == value),
        title=tip,
        on_click=emit(SetTrajectoryWindow(value)),
      ) <| label
    }
  ]
}

///|
/// One colour chip per span kind; clicking toggles visibility of that kind.
fn trajectory_legend(
  emit : @cmd.Emit[Msg],
  hidden_kinds : Array[String],
) -> @html.Html {
  let entries : Array[(String, String)] = [
    ("turn", "turn"),
    ("llm", "model"),
    ("tool", "tool"),
    ("workflow", "mbtx"),
    ("ptc", "ptc"),
    ("job", "job"),
    ("wait", "wait"),
    ("milestone", "milestone"),
  ]
  @html.div(class="waterfall-legend") <| [
    for entry in entries => {
      let hidden = hidden_kinds.contains(entry.0)
      @html.button(
        class=class_with("waterfall-legend-item", "muted", hidden),
        title=if hidden {
          "Show \{entry.1} spans"
        } else {
          "Hide \{entry.1} spans"
        },
        on_click=emit(ToggleTrajectoryKind(entry.0)),
      ) <| [
        @html.span(class="waterfall-swatch kind-\{entry.0}") <| "",
        @html.span(class="waterfall-legend-label") <| entry.1,
      ]
    }
  ]
}

///|
/// One row: the indent, the label, and the bar placed on the shared axis.
fn waterfall_row(
  emit : @cmd.Emit[Msg],
  row : @trajectory.WaterfallRow,
  collapsible~ : Bool,
  collapsed~ : Bool,
  loading_turn~ : Bool,
  on_critical~ : Bool,
  children~ : Array[@trajectory.WaterfallRow],
  badge? : LaneBadge,
  is_sub_lane~ : Bool,
  show_caption_title~ : Bool,
  turn_summary? : @trajectory.TurnSummaryStats,
  focused~ : Bool,
  even~ : Bool,
  desktop_jobs~ : Bool,
  job_toggles~ : Array[JobToggle],
) -> @html.Html {
  let span = row.span
  // An envelope shows what it contains as ticks, so the shape of the work
  // reads without expanding a thousand rows. Deduplicate quantized ticks at
  // 0.1% resolution so large collapsed turns do not pile hundreds of identical
  // DOM nodes into one pixel column.
  let seen_ticks : Map[String, Bool] = Map([])
  let ticks : Array[@html.Html] = []
  let seen_diamonds : Map[String, Bool] = Map([])
  let diamonds : Array[@html.Html] = []
  for child in children {
    let left_q = round1(child.left_percent)
    let width_q = round1(child.width_percent)
    let kind_tag = child.span.kind.tag()
    let status_tag = child.span.status.tag()
    let tick_key = "\{kind_tag}|\{status_tag}|\{left_q}|\{width_q}"
    if seen_ticks.get(tick_key) is None {
      seen_ticks[tick_key] = true
      ticks.push(
        @html.div(
          class="waterfall-tick kind-\{kind_tag} status-\{status_tag}",
          style=["left: \{left_q}%", "width: \{width_q}%"],
        ) <| "",
      )
    }
    if span.kind is (Run | Turn) && child.span.status is Failed {
      let mid = child.left_percent + child.width_percent / 2.0
      let d_key = round1((mid * 2.0).round() / 2.0)
      if seen_diamonds.get(d_key) is None {
        seen_diamonds[d_key] = true
        diamonds.push(
          @html.div(class="waterfall-fail-diamond", style=["left: \{d_key}%"]) <| "",
        )
      }
    }
  }
  let indent = span.depth * 14
  let class_names = [
      "waterfall-row",
      if even {
        "waterfall-row-even"
      } else {
        ""
      },
      "kind-\{span.kind.tag()}",
      "status-\{span.status.tag()}",
      match span.tag {
        Some(tag) => "tag-\{tag.tag()}"
        None => ""
      },
      if on_critical {
        "critical"
      } else {
        ""
      },
      if focused {
        "job-focus"
      } else {
        ""
      },
      if row.open_right_edge {
        "open"
      } else {
        ""
      },
      if collapsed {
        "collapsed"
      } else {
        ""
      },
    ]
    .filter(name => !name.is_empty())
    .join(" ")
  @html.div(class=class_names) <| [
    @html.div(class="waterfall-label", style=["padding-left: \{indent}px"]) <| [
      match collapsible {
        // A row with children folds its subtree; a leaf keeps the space so
        // labels stay aligned down the column.
        true =>
          @html.button(
            class="waterfall-toggle",
            title=if loading_turn {
              "Loading steps for this turn…"
            } else if collapsed {
              "Show what this step did"
            } else {
              "Hide what this step did"
            },
            on_click=emit(ToggleTrajectorySpan(row.span.id)),
          ) <| (if loading_turn {
            "…"
          } else if collapsed {
            "▸"
          } else {
            "▾"
          })
        false => @html.span(class="waterfall-toggle placeholder") <| ""
      },
      match badge {
        Some(badge) =>
          @html.span(
            class="lane-role \{badge.role.class_name()}",
            title=badge.title,
          ) <| badge.role.glyph()
        None => @html.nothing
      },
      @html.span(class="waterfall-dot") <| "",
      {
        let (name_class, name_text) = waterfall_row_name(span, is_sub_lane~)
        @html.span(class=name_class) <| name_text
      },
      match
        waterfall_caption(span, show_title=show_caption_title, is_sub_lane~) {
        "" => @html.nothing
        caption => @html.span(class="waterfall-caption") <| caption
      },
      ..span_status_chips(span),
      // The way into each named job's own output. It sits beside the label
      // rather than behind a hover, because "what did this job print" is the
      // first question a long job or wait row raises.
      ..[
        for toggle in job_toggles => {
          if desktop_jobs {
            let label = if toggle.unavailable {
              if job_toggles.length() == 1 {
                "No record"
              } else {
                "\{job_id_of_key(toggle.key)} · No record"
              }
            } else if job_toggles.length() == 1 {
              "Jobs ↗"
            } else {
              "\{job_id_of_key(toggle.key)} · Jobs ↗"
            }
            @html.button(
              class=class_with("job-log-button", "muted", toggle.unavailable),
              disabled=toggle.unavailable,
              title=if toggle.unavailable {
                "No saved record found in Background Jobs for \{job_id_of_key(toggle.key)}"
              } else {
                "Open \{job_id_of_key(toggle.key)} in Background Jobs"
              },
              on_click=emit(
                OpenDesktopJob(toggle.key, Some(span.started_at_ms)),
              ),
            ) <| label
          } else {
            let label = if job_toggles.length() == 1 {
              ".out"
            } else {
              "\{job_id_of_key(toggle.key)}.out"
            }
            @html.button(
              class="job-log-button",
              title=if toggle.open {
                "Hide what \{job_id_of_key(toggle.key)} printed"
              } else {
                "Show what \{job_id_of_key(toggle.key)} printed"
              },
              attrs=@html.Attrs::build().aria_expanded(
                if toggle.open {
                  "true"
                } else {
                  "false"
                },
              ),
              on_click=emit(ToggleJobLog(toggle.key)),
            ) <| (if toggle.open { "▾ \{label}" } else { "▸ \{label}" })
          }
        }
      ],
      @html.div(class="waterfall-duration") <| [
        @html.a(
          class="waterfall-open",
          href=open_href(span),
          title="Open this step in its session's log",
        ) <| "↗",
        @html.span(class="waterfall-ms") <| duration_label(row.duration_ms),
      ],
    ],
    @html.div(class="waterfall-track") <| [
      @html.div(
        class="waterfall-bar",
        style=[
          "left: \{round1(row.left_percent)}%",
          "width: \{round1(row.width_percent)}%",
        ],
      ) <| "",
      ..ticks,
      ..diamonds,
    ],
    waterfall_tooltip(
      span,
      row,
      turn_summary,
      display_name=waterfall_display_name(span, is_sub_lane~),
    ),
  ]
}

///|
/// Compact inline badge (`S1`) for child-session turns so row width goes to the task summary.
fn waterfall_row_name(
  span : @trajectory.TrajectorySpan,
  is_sub_lane~ : Bool,
) -> (String, String) {
  if is_sub_lane && span.kind is Turn && span.label.has_prefix("Turn ") {
    ("waterfall-name waterfall-sub-badge", "S\{span.label[5:].to_owned()}")
  } else {
    ("waterfall-name", span.label)
  }
}

///|
/// Distinguish child-session turns (`Sub-turn N`) from root-session turns (`Turn N`)
/// in hover cards so a subagent's own `Turn 1` never reads like a backward jump.
fn waterfall_display_name(
  span : @trajectory.TrajectorySpan,
  is_sub_lane~ : Bool,
) -> String {
  if is_sub_lane && span.kind is Turn && span.label.has_prefix("Turn ") {
    "Sub-turn \{span.label[5:].to_owned()}"
  } else {
    span.label
  }
}

///|
/// Condense a multi-line turn prompt onto one line so `.waterfall-caption`
/// displays a readable summary instead of breaking layout or truncating early.
fn single_line_caption(text : String) -> String {
  let parts : Array[String] = []
  for part in text.trim().to_owned().split("\n") {
    let trimmed = part.trim().to_owned()
    if !trimmed.is_empty() {
      parts.push(trimmed)
    }
  }
  parts.join(" ")
}

///|
/// The right-hand caption of a row: each main `Turn` displays its own prompt
/// (`metadata["prompt"]`) so multi-turn timelines do not repeat the session
/// title on every turn; `Run` rows, unprompted fixture turns, and a sub-agent's
/// initial turn keep the lane title when `show_title` is set, plus job ids.
fn waterfall_caption(
  span : @trajectory.TrajectorySpan,
  show_title~ : Bool,
  is_sub_lane~ : Bool,
) -> String {
  let raw_job = if !span.job_ids.is_empty() {
    span.job_ids.join(", ")
  } else {
    span.job_id.unwrap_or("")
  }
  let job = if !raw_job.is_empty() && span.label.contains(raw_job) {
    ""
  } else {
    raw_job
  }
  let turn_prompt = if span.kind is Turn &&
    (!is_sub_lane || span.label != "Turn 1") {
    match span.metadata.get("prompt") {
      Some(String(prompt)) => single_line_caption(prompt)
      _ => ""
    }
  } else {
    ""
  }
  let label_note = if !turn_prompt.is_empty() {
    turn_prompt
  } else if show_title && !span.title.is_empty() {
    span.title
  } else {
    ""
  }
  match (!label_note.is_empty(), !job.is_empty()) {
    (true, true) => "\{label_note} · \{job}"
    (true, false) => label_note
    (false, true) => job
    (false, false) => ""
  }
}

///|
/// A human duration: milliseconds, then seconds, then minutes, hours and days,
/// so neither a 3 ms tool call nor a run resumed over a week reads as a raw
/// millisecond count.
fn duration_label(ms : Int64) -> String {
  if ms < 1_000L {
    "\{ms} ms"
  } else if ms < 59_950L {
    let seconds = round1(ms.to_double() / 1_000.0)
    "\{seconds} s"
  } else if ms < 60_000L {
    "1m 0s"
  } else if ms < 3_600_000L {
    let minutes = ms / 60_000L
    "\{minutes}m \{ms % 60_000L / 1_000L}s"
  } else if ms < 86_400_000L {
    let hours = ms / 3_600_000L
    "\{hours}h \{ms % 3_600_000L / 60_000L}m"
  } else {
    let days = ms / 86_400_000L
    "\{days}d \{ms % 86_400_000L / 3_600_000L}h"
  }
}

///|
/// A token count in the unit a reader can hold in mind: `86.2k`, `116.0M`.
/// A run bills hundreds of millions of prompt tokens across its model calls,
/// which as a bare number is unreadable.
fn token_label(tokens : Int64) -> String {
  let value = tokens.to_double()
  if value < 1_000.0 {
    "\{tokens}"
  } else if value < 999_950.0 {
    "\{round1(value / 1_000.0)}k"
  } else {
    "\{round1(value / 1_000_000.0)}M"
  }
}

///|
/// One decimal place, without the trailing `.0`.
fn round1(value : Double) -> String {
  let scaled = (value * 10.0).round()
  let whole = (scaled / 10.0).to_int()
  let fraction = scaled.to_int() % 10
  if fraction == 0 {
    "\{whole}"
  } else {
    "\{whole}.\{fraction}"
  }
}

///|
/// One `/api/trajectory/<id>` answer: the whole document, or the `unchanged`
/// acknowledgement a poll gets when no participating file moved.
priv enum TrajectoryReply {
  Trace(@trajectory.Trajectory, String?, @trajectory.TrajectoryLazySummary?)
  Unchanged
}

///|
/// Decode a `/api/trajectory/<id>` body, with the cursor it carries. `None`
/// covers both a network failure and a body this build cannot read; the caller
/// shows `model.status`.
fn parse_trajectory_reply(text : String) -> TrajectoryReply? {
  decode_trajectory_reply_js(text)
}

///|
/// Index rows by their parent id once per render so each row checks
/// collapsibility and draws child ticks in O(1).
fn span_children_map(
  rows : Array[@trajectory.WaterfallRow],
) -> Map[String, Array[@trajectory.WaterfallRow]] {
  let children_of : Map[String, Array[@trajectory.WaterfallRow]] = Map([])
  for candidate in rows {
    match candidate.span.parent_id {
      Some(parent) =>
        match children_of.get(parent) {
          Some(bucket) => bucket.push(candidate)
          None => children_of[parent] = [candidate]
        }
      None => ()
    }
  }
  children_of
}

///|
/// The rows a reader can currently see: everything, minus the descendants of a
/// span they folded away.
///
/// Rows arrive in tree pre-order with their depth, so one pass with a stack of
/// the current ancestors answers "is anything above me collapsed?" without
/// walking parent pointers or rebuilding the tree here.
fn visible_rows(
  rows : Array[@trajectory.WaterfallRow],
  collapsed : Array[String],
) -> Array[@trajectory.WaterfallRow] {
  if collapsed.is_empty() {
    return rows
  }
  let collapsed_set : Map[String, Bool] = Map([])
  for id in collapsed {
    collapsed_set[id] = true
  }
  let ancestors : Array[String] = []
  let visible : Array[@trajectory.WaterfallRow] = []
  for row in rows {
    let depth = row.span.depth
    while ancestors.length() > depth && ancestors.length() > 0 {
      let _ = ancestors.pop()
    }
    let hidden = ancestors.any(id => collapsed_set.get(id) is Some(_))
    // A folded row still moves the stack itself: it is on the path for its own
    // children even though they are not drawn.
    ancestors.push(row.span.id)
    if !hidden {
      visible.push(row)
    }
  }
  visible
}

///|
/// The run's headline numbers, as cards: duration, shape, where the time
/// went, and how many steps failed.
fn trajectory_stats(
  trace : @trajectory.Trajectory,
  wall : Int64,
  busy : Int64,
  median_turn : Int64?,
  waiting : Int64,
  errors : Int32,
) -> @html.Html {
  let share = (ms : Int64) => {
    if busy <= 0L {
      "—"
    } else {
      "\{round1(ms.to_double() / busy.to_double() * 100.0)}% of busy"
    }
  }
  let turn_note = match median_turn {
    Some(med) => "median \{duration_label(med)}"
    None => "\{trace.stats.span_count} spans"
  }
  @html.div(class="trajectory-stats") <| [
    stat_card(
      "duration",
      duration_label(wall),
      "\{clock_label(trace.t0_ms)} → \{clock_label(trace.t_end_ms)}",
    ),
    stat_card(
      "agents · turns",
      "\{trace.stats.session_count} · \{trace.stats.turn_count}",
      turn_note,
    ),
    stat_card(
      "model",
      duration_label(trace.stats.llm_ms),
      share(trace.stats.llm_ms),
    ),
    stat_card(
      "tools",
      duration_label(trace.stats.tool_ms),
      share(trace.stats.tool_ms),
    ),
    stat_card(
      "waiting",
      duration_label(waiting),
      "job_wait inside jobs, merged",
    ),
    stat_card(
      "tokens",
      token_label(trace.stats.prompt_tokens),
      "\{token_label(trace.stats.completion_tokens)} out",
    ),
    error_card(errors),
  ]
}

///|
fn stat_card(label : String, value : String, note : String) -> @html.Html {
  @html.div(class="stat") <| [
    @html.div(class="stat-label") <| label,
    @html.div(class="stat-value") <| value,
    @html.div(class="stat-note") <| note,
  ]
}

///|
/// The failure count summary card.
fn error_card(errors : Int32) -> @html.Html {
  @html.div(class="stat") <| [
    @html.div(class="stat-label") <| "errors",
    @html.div(class=if errors > 0 { "stat-value bad" } else { "stat-value" }) <| "\{errors}",
    @html.div(class="stat-note") <| (if errors > 0 {
      "see Failures filter"
    } else {
      "none"
    }),
  ]
}

///|
/// The wall-clock time of an instant in the browser's local timezone, as `HH:MM`.
fn clock_label(ms : Int64) -> String {
  let text = format_unix_ms_local(ms.to_double())
  if text.length() >= 16 {
    text[11:16].to_owned()
  } else {
    text
  }
}

///|
/// What the axis is showing, said beside the toggles so the numbers and the
/// bars cannot read as a contradiction.
fn axis_note(compact : Bool, wall : Int64) -> String {
  let wall_note = "wall \{duration_label(wall)}"
  if compact {
    "\{wall_note} · idle folded"
  } else {
    "\{wall_note} · idle at scale"
  }
}

///|
fn waterfall_tooltip(
  span : @trajectory.TrajectorySpan,
  row : @trajectory.WaterfallRow,
  turn_summary : @trajectory.TurnSummaryStats?,
  display_name~ : String,
) -> @html.Html {
  let start_clock = clock_label(span.started_at_ms)
  let end_clock = match span.ended_at_ms {
    Some(end) => clock_label(end)
    None => "now"
  }
  let head = "\{display_name} · \{start_clock} – \{end_clock} · \{duration_label(row.duration_ms)}"
  let rows : Array[@html.Html] = []
  if turn_summary is Some(summary) {
    let pct = (ms : Int64) => {
      if row.duration_ms <= 0L {
        0
      } else {
        (ms.to_double() / row.duration_ms.to_double() * 100.0).round().to_int()
      }
    }
    rows.push(
      @html.div(class="wf-tip-row") <| [
        @html.span(class="waterfall-swatch kind-llm") <| "",
        @html.span() <| "LLM \{summary.llm_count} calls · \{duration_label(summary.llm_ms)} · \{pct(summary.llm_ms)}%",
      ],
    )
    rows.push(
      @html.div(class="wf-tip-row") <| [
        @html.span(class="waterfall-swatch kind-tool") <| "",
        @html.span() <| "Tools \{summary.tool_count} calls · \{duration_label(summary.tool_ms)} · \{pct(summary.tool_ms)}%",
      ],
    )
    if summary.failed_count > 0 {
      rows.push(
        @html.div(class="wf-tip-row") <| [
          @html.span(class="waterfall-swatch status-failed") <| "",
          @html.span() <| "Failed \{summary.failed_count} · \{duration_label(summary.failed_ms)}",
        ],
      )
    }
    if summary.wait_ms > 0L {
      rows.push(
        @html.div(class="wf-tip-row") <| [
          @html.span(class="waterfall-swatch kind-wait") <| "",
          @html.span() <| "Waiting \{duration_label(summary.wait_ms)} · \{pct(summary.wait_ms)}%",
        ],
      )
    }
  }
  let children : Array[@html.Html] = [@html.div(class="wf-tip-title") <| head]
  if !rows.is_empty() {
    children.push(@html.div(class="wf-tip-rows") <| rows)
  }
  children.push(@html.div(class="wf-tip-meta") <| tooltip_text(span, row))
  @html.div(class="waterfall-tip") <| children
}

///|
/// The hover card under a row: what the step is, how it ended, and what the
/// log recorded about it. Kept as DOM text so it survives without JS.
fn tooltip_text(
  span : @trajectory.TrajectorySpan,
  row : @trajectory.WaterfallRow,
) -> String {
  let state = if row.open_right_edge { "running" } else { span.status.tag() }
  let brief = match span.metadata.get("brief") {
    Some(String(brief)) => "\n\{brief}"
    _ => ""
  }
  let role = match span.metadata.get("role") {
    Some(String(role)) if !role.trim().is_empty() => "\nrole: \{role}"
    _ => ""
  }
  let task_text = match span.metadata.get("task") {
    Some(String(task)) if !task.trim().is_empty() => Some(task)
    _ => None
  }
  let task = match task_text {
    Some(task) => "\ntask: \{task}"
    None => ""
  }
  let prompt = match span.metadata.get("prompt") {
    Some(String(prompt)) =>
      match task_text {
        Some(task) if task == prompt => ""
        _ => "\nprompt: \{prompt}"
      }
    _ => ""
  }
  let timing = match span.metadata.get("timing") {
    Some(String("exact")) | Some(String("measured")) => "\ntiming: exact"
    Some(String("wait_estimated")) => "\ntiming: estimated from job_wait"
    Some(String("missing_start")) => "\ntiming: point (missing start timestamp)"
    Some(String("open_at_program_end")) => "\ntiming: bounded at program end"
    Some(String("unknown")) => "\ntiming: unknown (point marker)"
    _ => ""
  }
  let ttfb = match span.metadata.get("ttfb_ms") {
    Some(Number(ms, ..)) if ms >= 0.0 =>
      "\nttfb: \{duration_label(ms.to_int64())}"
    _ => ""
  }
  let retries = match span.metadata.get("stream_retries") {
    Some(Number(count, ..)) if count > 0.0 => {
      let category = match span.metadata.get("stream_retry_category") {
        Some(String(c)) => " [\{c}]"
        _ => ""
      }
      let reason = match span.metadata.get("stream_retry_reason") {
        Some(String(r)) => " (\{r})"
        _ => ""
      }
      "\nretries: \{count.to_int()}\{category}\{reason}"
    }
    _ => ""
  }
  let failure_category = match span.metadata.get("failure_category") {
    Some(String(c)) => "\ncategory: \{c}"
    _ => ""
  }
  let slack = match span.metadata.get("slack_ms") {
    Some(Number(ms, ..)) =>
      if ms <= 0.0 {
        "\nslack: 0 ms (blocking wait)"
      } else {
        "\nslack: \{duration_label(ms.to_int64())}"
      }
    _ => ""
  }
  let unwaited = match span.metadata.get("unwaited") {
    Some(True) => "\nunwaited: job was not awaited before turn ended"
    _ => ""
  }
  "\{span.kind.tag()} · \{state}\{role}\{task}\{ttfb}\{timing}\{retries}\{failure_category}\{slack}\{unwaited}\{brief}\{prompt}"
}

///|
fn span_status_chips(span : @trajectory.TrajectorySpan) -> Array[@html.Html] {
  let chips : Array[@html.Html] = []
  if span.metadata.get("stream_retries") is Some(Number(n, ..)) && n > 0.0 {
    chips.push(
      @html.span(
        class="wf-chip wf-chip-retry",
        title="Stream retried \{n.to_int()} time(s) before first output",
      ) <| "retried ×\{n.to_int()}",
    )
  }
  if span.kind is Turn && span.status is Yielded {
    chips.push(
      @html.span(
        class="wf-chip wf-chip-yield",
        title="Turn yielded at context budget",
      ) <| "yielded",
    )
  }
  if span.metadata.get("unwaited") is Some(True) {
    chips.push(
      @html.span(
        class="wf-chip wf-chip-warn",
        title="Background job was not awaited before turn ended",
      ) <| "unwaited",
    )
  }
  if span.metadata.get("timing") is Some(String("wait_estimated")) {
    chips.push(
      @html.span(
        class="wf-chip wf-chip-est",
        title="End time estimated from job_wait",
      ) <| "est",
    )
  }
  chips
}

///|
/// The activity strip: how many calls started in each slice of the axis, with
/// folded idle blocks, day boundaries, and start/end bounds embedded directly.
fn trajectory_activity(
  buckets : Array[@trajectory.ActivityBucket],
  axis : @trajectory.TimeAxis,
  win_start : Int64,
  win_end : Int64,
  ticks : Array[@trajectory.AxisTick],
  compact~ : Bool,
  tz_label~ : String,
) -> @html.Html {
  let mut peak = 1
  for bucket in buckets {
    let total = bucket.llm + bucket.tool
    if total > peak {
      peak = total
    }
  }
  let columns : Array[@html.Html] = [
    for bucket in buckets => {
      let total = bucket.llm + bucket.tool
      let height = if total > 0 {
        let raw = total.to_double() / peak.to_double() * 80.0
        if raw < 5.0 {
          5.0
        } else {
          raw
        }
      } else {
        0.0
      }
      @html.div(
        class="activity-col",
        title="\{bucket.llm} model · \{bucket.tool} tool · \{bucket.failed} failed",
      ) <| [
        if bucket.failed > 0 {
          @html.div(class="activity-error") <| ""
        } else {
          @html.nothing
        },
        if total > 0 {
          @html.div(class="activity-bar", style=["height: \{round1(height)}%"]) <| [
            if bucket.llm > 0 {
              @html.div(class="activity-seg llm", style=["flex: \{bucket.llm}"]) <| ""
            } else {
              @html.nothing
            },
            if bucket.tool > 0 {
              @html.div(
                class="activity-seg tool",
                style=["flex: \{bucket.tool}"],
              ) <| ""
            } else {
              @html.nothing
            },
          ]
        } else {
          @html.nothing
        },
      ]
    }
  ]
  let gap_blocks : Array[@html.Html] = []
  let total = if axis.length_ms > 0L { axis.length_ms.to_double() } else { 1.0 }
  let mut cursor = 0L
  for i in 0..<axis.gaps.length() {
    let seg = axis.segments[i]
    cursor = cursor + (seg.1 - seg.0)
    let (gap_start, gap_end) = axis.gaps[i]
    let gap_left = cursor.to_double() / total * 100.0
    let gap_width = axis.gap_ms.to_double() / total * 100.0
    if gap_width >= 2.2 && gap_end - gap_start >= 60_000L {
      let gap_text = duration_label(gap_end - gap_start)
      gap_blocks.push(
        @html.div(
          class="activity-gap",
          title="idle \{gap_text}",
          style=["left: \{round1(gap_left)}%", "width: \{round1(gap_width)}%"],
        ) <| gap_text,
      )
    }
    cursor = cursor + axis.gap_ms
  }
  let day_marks : Array[@html.Html] = []
  let start_day = day_label(format_unix_ms_local(win_start.to_double()))
  let mut has_near_start = false
  let mut last_day_pct = -100.0
  for tick in ticks {
    if tick.is_day {
      let pct = tick_percent(tick, axis)
      if pct - last_day_pct < 12.0 {
        continue
      }
      if pct < 10.0 {
        has_near_start = true
      }
      day_marks.push(
        @html.span(
          class=if pct >= 88.0 {
            "activity-day-mark end"
          } else {
            "activity-day-mark"
          },
          style=["left: \{round1(pct)}%"],
        ) <| day_label(format_unix_ms_local(tick.at_ms.to_double())),
      )
      last_day_pct = pct
    }
  }
  if !has_near_start {
    day_marks.insert(
      0,
      @html.span(class="activity-day-mark", style=["left: 0%"]) <| start_day,
    )
  }
  @html.div(class="activity-strip") <| [
    @html.div(class="activity-row") <| [
      @html.div(class="activity-meta") <| [
        @html.div(class="activity-title") <| "ACTIVITY",
        @html.div(class="activity-note") <| (if compact {
          "calls per slice · idle folded · \{tz_label}"
        } else {
          "calls per slice · idle at scale · \{tz_label}"
        }),
        @html.div(class="activity-key") <| [
          @html.span(class="activity-key-item") <| [
            @html.span(class="waterfall-swatch kind-llm") <| "",
            @html.span() <| "LLM call",
          ],
          @html.span(class="activity-key-item") <| [
            @html.span(class="waterfall-swatch kind-tool") <| "",
            @html.span() <| "Tool call",
          ],
          @html.span(class="activity-key-item") <| [
            @html.span(class="activity-error sample") <| "",
            @html.span() <| "Error",
          ],
        ],
      ],
      @html.div(class="activity-track-wrap") <| [
        @html.div(class="activity-days") <| day_marks,
        @html.div(class="activity-columns") <| [..columns, ..gap_blocks],
        @html.div(class="activity-bounds") <| [
          @html.span() <| clock_label(win_start),
          @html.span() <| clock_label(win_end),
        ],
      ],
    ],
  ]
}

///|
/// The log position a row opens: its session, and the durable event the span
/// was read from. Without a sequence the session alone is still worth opening.
fn open_href(span : @trajectory.TrajectorySpan) -> String {
  match span.sequence {
    Some(sequence) =>
      "#s=\{encode_uri_component(span.session_id)}&seq=\{sequence}"
    None => "#s=\{encode_uri_component(span.session_id)}"
  }
}

///|
/// What a lane is: the run's own session, or an agent the run spawned.
priv enum LaneRole {
  Main
  Sub
}

///|
fn LaneRole::glyph(self : LaneRole) -> String {
  match self {
    Main => "◆"
    Sub => "◇"
  }
}

///|
fn LaneRole::class_name(self : LaneRole) -> String {
  match self {
    Main => "lane-role-main"
    Sub => "lane-role-sub"
  }
}

///|
/// A lane's role, shown once at the head of its rows.
priv struct LaneBadge {
  role : LaneRole
  title : String
}

///|
/// Where one mark sits on the drawn axis, as a percentage of its width.
fn tick_percent(
  tick : @trajectory.AxisTick,
  axis : @trajectory.TimeAxis,
) -> Double {
  let length = if axis.length_ms > 0L {
    axis.length_ms.to_double()
  } else {
    1.0
  }
  tick.axis_ms.to_double() / length * 100.0
}

///|
let month_names : Array[String] = [
  "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
]

///|
/// The text of one time-scale mark: a date at a day boundary, otherwise a clock
/// time, with seconds when the step is below a minute.
fn tick_label(tick : @trajectory.AxisTick, step_ms : Int64) -> String {
  tick_label_from(format_unix_ms_local(tick.at_ms.to_double()), tick, step_ms)
}

///|
/// Pure formatter over a `YYYY-MM-DD HH:MM` timestamp string.
fn tick_label_from(
  stamp : String,
  tick : @trajectory.AxisTick,
  step_ms : Int64,
) -> String {
  if tick.is_day {
    return day_label(stamp)
  }
  if stamp.length() < 16 {
    return stamp
  }
  let clock = stamp[11:16].to_owned()
  if step_ms < 60_000L {
    let seconds = tick.at_ms % 60_000L / 1_000L
    "\{clock}:\{if seconds < 10L { "0" } else { "" }}\{seconds}"
  } else {
    clock
  }
}

///|
/// A dated label like `Nov 1` from a `YYYY-MM-DD HH:MM` stamp.
fn day_label(stamp : String) -> String {
  if stamp.length() < 10 {
    return stamp
  }
  let month = decimal_prefix(stamp[5:7].to_owned()).to_int() - 1
  let day = decimal_prefix(stamp[8:10].to_owned()).to_int()
  if month < 0 || month >= 12 {
    return stamp[:10].to_owned()
  }
  "\{month_names[month]} \{day}"
}

///|
/// The dated scale above the waterfall, column-aligned with the bars.
fn trajectory_scale(
  ticks : Array[@trajectory.AxisTick],
  axis : @trajectory.TimeAxis,
  step_ms : Int64,
  tz_label : String,
  win_start : Int64,
  win_end : Int64,
) -> @html.Html {
  let labels : Array[@html.Html] = []
  for tick in ticks {
    let percent = tick_percent(tick, axis)
    let align_class = if percent <= 3.0 {
      "start"
    } else if percent >= 93.0 {
      "end"
    } else {
      ""
    }
    let class = [
        "scale-label",
        if tick.is_day {
          "day"
        } else {
          ""
        },
        align_class,
      ]
      .filter(s => !s.is_empty())
      .join(" ")
    labels.push(
      @html.span(
        class~,
        style=["left: \{round1(percent)}%"],
        title="\{format_unix_ms_local(tick.at_ms.to_double())} \{tz_label}",
      ) <| tick_label(tick, step_ms),
    )
  }
  let start_day = day_label(format_unix_ms_local(win_start.to_double()))
  let end_day = day_label(format_unix_ms_local(win_end.to_double()))
  let range_text = if start_day == end_day {
    "\{start_day} · \{clock_label(win_start)} – \{clock_label(win_end)}"
  } else {
    "\{start_day} \{clock_label(win_start)} – \{end_day} \{clock_label(win_end)}"
  }
  @html.div(class="waterfall-scale") <| [
    @html.div(class="scale-corner") <| [
      @html.span(
        class="scale-corner-range",
        title="\{range_text} (\{tz_label})",
      ) <| range_text,
      @html.span(class="scale-corner-unit") <| "BUSY",
    ],
    @html.div(class="scale-track") <| labels,
  ]
}

///|
/// The grid the scale casts down the rows: one hairline per mark plus the end
/// hairline marking where active work stops.
fn trajectory_grid(
  ticks : Array[@trajectory.AxisTick],
  axis : @trajectory.TimeAxis,
  end_percent : Double,
) -> @html.Html {
  let lines : Array[@html.Html] = []
  for tick in ticks {
    lines.push(
      @html.div(
        class=if tick.is_day {
          "waterfall-grid-line day"
        } else {
          "waterfall-grid-line"
        },
        style=["left: \{round1(tick_percent(tick, axis))}%"],
      ) <| "",
    )
  }
  lines.push(
    @html.div(
      class="waterfall-end-line",
      style=["left: \{round1(end_percent)}%"],
    ) <| "",
  )
  @html.div(class="waterfall-grid") <| [
    @html.div(class="waterfall-grid-pad") <| "",
    @html.div(class="waterfall-grid-track") <| lines,
  ]
}

///|
/// One background job's log, opened under the row that named it: the state the
/// job ended in, then the text it wrote.
///
/// The text comes from the job's own file, not from the session log — a job can
/// print megabytes the transcript never carries. A long log is read from its
/// tail, and the block says so rather than pretending to show the beginning.
fn job_log_block(
  emit : @cmd.Emit[Msg],
  model : Model,
  span : @trajectory.TrajectorySpan,
  key : String,
) -> @html.Html {
  let panel = match model.trajectory_jobs.get(key) {
    Some(panel) => panel
    None => Loading
  }
  let indent = span.depth * 14 + 24
  @html.div(class="job-log", style=["margin-left: \{indent}px"]) <| [
    @html.div(class="job-log-head") <| [
      @html.span(class="job-log-title") <| job_log_title(panel, key),
      @html.button(
        class="job-log-close",
        title="Hide this job's output",
        on_click=emit(ToggleJobLog(key)),
      ) <| "Hide",
    ],
    ..job_log_body(panel),
  ]
}

///|
/// What the block's header says: which job, how it ended, and how much it
/// wrote. The job id stays in the header so a reader who scrolled past the row
/// still knows which one this is.
fn job_log_title(panel : JobPanel, key : String) -> String {
  let job_id = job_id_of_key(key)
  match panel {
    Loading => "job \{job_id} · reading its log…"
    Missing(_) => "job \{job_id}"
    Shown(log) => {
      let state = job_state_label(log.summary.state, log.summary.exit_code)
      "job \{job_id} · \{state} · \{job_bytes_label(log.summary.output_bytes)}"
    }
  }
}

///|
/// How a job ended, in the words the panel uses: a finished job carries its
/// exit code, because `exited 0` and `exited 2` are the difference a reader is
/// looking for.
fn job_state_label(state : String, exit_code : Int32?) -> String {
  match (state, exit_code) {
    ("exited", Some(code)) => "exited \{code}"
    (_, Some(code)) => "\{state} \{code}"
    _ => state
  }
}

///|
/// A byte count in the unit a reader can hold: job logs run from a few lines to
/// tens of megabytes.
fn job_bytes_label(bytes : Int64) -> String {
  let value = bytes.to_double()
  if bytes < 1_024L {
    "\{bytes} B"
  } else if bytes < 1_048_576L {
    "\{round1(value / 1_024.0)} KB"
  } else {
    "\{round1(value / 1_048_576.0)} MB"
  }
}

///|
/// The block below the header: the log itself, or why there is none.
fn job_log_body(panel : JobPanel) -> Array[@html.Html] {
  let alert = why => {
    @html.div(class="job-log-error", attrs=@html.Attrs::build().role("alert")) <| why
  }
  match panel {
    Loading => [@html.div(class="job-log-status") <| "reading…"]
    // A missing record is an error, not an empty log: the two look alike on
    // screen otherwise, and the reader would keep waiting for text.
    Missing(why) => [alert(why)]
    Shown(log) =>
      match log.problem {
        Some(why) => [alert(why)]
        None => {
          let notes : Array[@html.Html] = []
          if log.head_omitted {
            notes.push(
              @html.div(class="job-log-note") <| "earlier output is not shown: this is the tail of \{job_bytes_label(log.size)}",
            )
          }
          if log.summary.output_truncated {
            notes.push(
              @html.div(class="job-log-note") <| "the engine stopped keeping this job's whole log",
            )
          }
          if log.summary.invalid_utf8 {
            notes.push(
              @html.div(class="job-log-note") <| "the log holds bytes that are not text; they read as replacement characters",
            )
          }
          if log.text.is_blank() {
            notes.push(@html.div(class="job-log-status") <| "no output yet")
          }
          let body : Array[@html.Html] = []
          if !log.text.is_blank() {
            body.push(@html.pre(class="job-log-text") <| log.text)
          }
          body.append(notes)
          body
        }
      }
  }
}
