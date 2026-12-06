///|
/// One row of the waterfall: where its bar starts and how wide it is on the
/// shared time axis, in percent.
///
/// `left_percent` and `width_percent` are positions inside the run's window, so
/// a renderer only needs to place a bar inside a container rather than reason
/// about milliseconds. A span that is still running is laid out against the
/// caller's clock, which is what makes the bar grow instead of sitting at zero.
pub(all) struct WaterfallRow {
  span : TrajectorySpan
  left_percent : Double
  width_percent : Double
  duration_ms : Int64
  /// Where the span ends relative to the window: `true` when that edge is the
  /// reader's clock rather than a recorded end.
  open_right_edge : Bool
}

///|
/// Narrowest bar worth drawing, in percent. A 3 ms tool call in a 20-minute run
/// would otherwise be sub-pixel and read as "nothing happened here".
const MinBarPercent : Double = 0.35

///|
/// Keep a percentage inside the drawable range.
fn clamp_percent(value : Double) -> Double {
  if value.is_nan() {
    0.0
  } else if value < 0.0 {
    0.0
  } else if value > 100.0 {
    100.0
  } else {
    value
  }
}

///|
/// Lay one span out on the plain wall-clock window `[t0, t_end]`, ignoring any
/// idle time. Kept for callers that want the raw axis; the viewer uses
/// `layout_trajectory`, which collapses idle by default.
pub fn layout_span(
  span : TrajectorySpan,
  t0_ms : Int64,
  t_end_ms : Int64,
  now_ms : Int64,
) -> WaterfallRow {
  let axis = time_axis([span], t0_ms, t_end_ms, now_ms, compress=false)
  layout_span_on(axis, span, now_ms)
}

///|
/// The horizontal axis a waterfall is drawn on.
///
/// A run can be paused for days — a session resumed a week later — while the
/// work it holds spans a couple of hours. Drawn against the raw wall clock,
/// every bar would be a hairline at one end of an empty frame. So the axis is
/// the stretches where something was actually happening, with one narrow slot
/// per idle stretch between them: the shape of the work fills the frame, and a
/// gap still reads as a gap.
///
/// `gap_ms` is how much drawn room one collapsed idle stretch gets, in the same
/// milliseconds the segments are measured in. `0` means nothing was collapsed
/// and the axis is plain wall-clock time.
pub(all) struct TimeAxis {
  /// Ascending, non-overlapping `(start, end)` stretches drawn at real scale.
  segments : Array[(Int64, Int64)]
  /// The idle stretches folded away, in wall-clock milliseconds. A renderer
  /// prints how long each one was; `gap_ms` says how wide the sliver is.
  gaps : Array[(Int64, Int64)]
  gap_ms : Int64
  /// The axis length in those units.
  length_ms : Int64
  /// How many idle stretches were collapsed. `0` on a plain axis.
  idle_count : Int32
}

///|
/// How much of the frame all the collapsed idle may take. Twenty percent keeps
/// a run with many short gaps from turning into a ladder of spacers.
const MaxIdleShare : Double = 0.2

///|
fn axis_from_intervals(
  intervals : Array[(Int64, Int64)],
  win_start : Int64,
  win_end : Int64,
  compress~ : Bool,
) -> (TimeAxis, Int64, Int64) {
  if !compress || intervals.is_empty() {
    // Either compression is off or nothing but envelopes exists: use plain window.
    return (
      {
        segments: [(win_start, win_end)],
        gaps: [],
        gap_ms: 0L,
        length_ms: win_end - win_start,
        idle_count: 0,
      },
      win_start,
      win_end,
    )
  }
  intervals.sort_by((a, b) => a.0.compare(b.0))
  let merged : Array[(Int64, Int64)] = []
  for interval in intervals {
    let join = match merged.last() {
      Some(last) => interval.0 <= last.1
      None => false
    }
    if join {
      let last = merged.unsafe_get(merged.length() - 1)
      if interval.1 > last.1 {
        merged[merged.length() - 1] = (last.0, interval.1)
      }
    } else {
      merged.push(interval)
    }
  }
  let mut active = 0L
  for segment in merged {
    active = active + (segment.1 - segment.0)
  }
  let idle_count = merged.length() - 1
  let gap_ms = if idle_count == 0 || active <= 0L {
    0L
  } else {
    // One gap is a sliver of the active time, and all of them together are
    // capped so a run of a thousand stops still shows its work.
    let per_gap = active / 40L
    let budget = (active.to_double() * MaxIdleShare / idle_count.to_double()).to_int64()
    if per_gap < budget {
      per_gap
    } else {
      budget
    }
  }
  // The real stretches folded away, so a ruler can say how long each was.
  let gaps : Array[(Int64, Int64)] = []
  for i in 1..<merged.length() {
    let previous_end = merged[i - 1].1
    let next_start = merged[i].0
    if next_start > previous_end {
      gaps.push((previous_end, next_start))
    }
  }
  let length_ms = active + gap_ms * idle_count.to_int64()
  (
    {
      segments: merged,
      gaps,
      gap_ms,
      length_ms: if length_ms > 0L {
        length_ms
      } else {
        1L
      },
      idle_count,
    },
    win_start,
    win_end,
  )
}

///|
fn collect_span_intervals(
  spans : Array[TrajectorySpan],
  win_start : Int64,
  win_end : Int64,
  now_ms : Int64,
  out : Array[(Int64, Int64)],
) -> Unit {
  // Only work whose own duration means something draws the axis. A `Run` and a
  // `Turn` are envelopes: they are open from the first step to the last, so
  // including them would make every gap look like activity and nothing would
  // ever collapse. Their bars still span the gaps afterwards.
  for span in spans {
    if span.kind is Run || span.kind is Turn {
      continue
    }
    let raw_end = match span.ended_at_ms {
      Some(end) => end
      None => now_ms
    }
    let raw_end = if raw_end < span.started_at_ms {
      span.started_at_ms
    } else {
      raw_end
    }
    if raw_end < win_start || span.started_at_ms > win_end {
      continue
    }
    let clipped_start = if span.started_at_ms < win_start {
      win_start
    } else {
      span.started_at_ms
    }
    let clipped_end = if raw_end > win_end { win_end } else { raw_end }
    out.push((clipped_start, clipped_end))
  }
}

///|
fn axis_bounds(
  t0_ms : Int64,
  t_end_ms : Int64,
  now_ms : Int64,
  window_ms : Int64?,
) -> (Int64, Int64) {
  let full_end = if t_end_ms > now_ms { t_end_ms } else { now_ms }
  let win_start = match window_ms {
    Some(win) if win > 0L && full_end - t0_ms > win => full_end - win
    _ => t0_ms
  }
  let win_end = if full_end > win_start { full_end } else { win_start + 1L }
  (win_start, win_end)
}

///|
/// Build the axis for a set of spans, optionally clipped to the trailing
/// `window_ms` window, returning `(axis, window_start_ms, window_end_ms)`.
pub fn time_axis_window(
  spans : Array[TrajectorySpan],
  t0_ms : Int64,
  t_end_ms : Int64,
  now_ms : Int64,
  compress~ : Bool,
  window_ms~ : Int64? = None,
) -> (TimeAxis, Int64, Int64) {
  let (win_start, win_end) = axis_bounds(t0_ms, t_end_ms, now_ms, window_ms)
  if !compress {
    return axis_from_intervals([], win_start, win_end, compress=false)
  }
  let intervals : Array[(Int64, Int64)] = []
  collect_span_intervals(spans, win_start, win_end, now_ms, intervals)
  axis_from_intervals(intervals, win_start, win_end, compress~)
}

///|
/// Build the time axis from pre-merged busy intervals plus any newly loaded or
/// live spans, matching `time_axis_window` over the unpruned trace.
pub fn time_axis_from_busy_segments(
  segments : Array[(Int64, Int64)],
  extra_spans : Array[TrajectorySpan],
  t0_ms : Int64,
  t_end_ms : Int64,
  now_ms : Int64,
  compress~ : Bool,
  window_ms~ : Int64? = None,
) -> (TimeAxis, Int64, Int64) {
  let (win_start, win_end) = axis_bounds(t0_ms, t_end_ms, now_ms, window_ms)
  if !compress {
    return axis_from_intervals([], win_start, win_end, compress=false)
  }
  let intervals : Array[(Int64, Int64)] = []
  for seg in segments {
    let seg_end = if seg.1 < seg.0 { seg.0 } else { seg.1 }
    if seg_end < win_start || seg.0 > win_end {
      continue
    }
    let clipped_start = if seg.0 < win_start { win_start } else { seg.0 }
    let clipped_end = if seg_end > win_end { win_end } else { seg_end }
    intervals.push((clipped_start, clipped_end))
  }
  collect_span_intervals(extra_spans, win_start, win_end, now_ms, intervals)
  axis_from_intervals(intervals, win_start, win_end, compress~)
}

///|
/// Compute merged active milliseconds from precomputed busy segments plus any
/// live or incrementally loaded spans.
pub fn busy_duration_ms_from_segments(
  segments : Array[(Int64, Int64)],
  extra_spans : Array[TrajectorySpan],
  t0_ms : Int64,
  t_end_ms : Int64,
  now_ms : Int64,
) -> Int64 {
  let (axis, _, _) = time_axis_from_busy_segments(
    segments,
    extra_spans,
    t0_ms,
    t_end_ms,
    now_ms,
    compress=true,
  )
  let mut active = 0L
  for seg in axis.segments {
    if seg.1 > seg.0 {
      active = active + (seg.1 - seg.0)
    }
  }
  active
}

///|
/// Build the axis for a set of spans.
///
/// `compress` folds every idle stretch between two pieces of work into
/// `gap_ms`; without it the axis is the plain window `[t0, t_end]`, which is
/// what a reader who wants the true idle time to be visible asks for.
pub fn time_axis(
  spans : Array[TrajectorySpan],
  t0_ms : Int64,
  t_end_ms : Int64,
  now_ms : Int64,
  compress~ : Bool,
) -> TimeAxis {
  time_axis_window(spans, t0_ms, t_end_ms, now_ms, compress~).0
}

///|
/// Total merged active milliseconds across all non-envelope spans of a trace.
pub fn busy_duration_ms(
  spans : Array[TrajectorySpan],
  t0_ms : Int64,
  t_end_ms : Int64,
  now_ms : Int64,
) -> Int64 {
  let axis = time_axis(spans, t0_ms, t_end_ms, now_ms, compress=true)
  let mut active = 0L
  for seg in axis.segments {
    if seg.1 > seg.0 {
      active = active + (seg.1 - seg.0)
    }
  }
  active
}

///|
/// Return only spans that intersect `[window_start, window_end]`.
pub fn spans_in_window(
  spans : Array[TrajectorySpan],
  window_start : Int64,
  window_end : Int64,
  now_ms : Int64,
) -> Array[TrajectorySpan] {
  spans.filter(span => {
    if span.kind is Run {
      return true
    }
    let end = span.ended_at_ms.unwrap_or(now_ms)
    let clamped_end = if end < span.started_at_ms {
      span.started_at_ms
    } else {
      end
    }
    clamped_end >= window_start && span.started_at_ms <= window_end
  })
}

///|
priv struct AxisLookup {
  axis : TimeAxis
  drawn_before : Array[Int64]
}

///|
fn AxisLookup::new(axis : TimeAxis) -> AxisLookup {
  let drawn_before : Array[Int64] = Array(capacity=axis.segments.length())
  let mut drawn = 0L
  for segment in axis.segments {
    drawn_before.push(drawn)
    drawn = drawn + (segment.1 - segment.0) + axis.gap_ms
  }
  { axis, drawn_before, }
}

///|
fn AxisLookup::position(self : AxisLookup, ms : Int64) -> Int64 {
  let axis = self.axis
  let segments = axis.segments
  let origin = match segments {
    [(start, _), ..] => start
    [] => 0L
  }
  if axis.idle_count == 0 {
    let offset = ms - origin
    return if offset < 0L { 0L } else { offset }
  }
  let mut lo = 0
  let mut hi = segments.length()
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    if segments[mid].1 < ms {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  if lo >= segments.length() {
    axis.length_ms
  } else {
    let segment = segments[lo]
    if ms <= segment.0 {
      self.drawn_before[lo]
    } else {
      self.drawn_before[lo] + (ms - segment.0)
    }
  }
}

///|
fn layout_span_with(
  lookup : AxisLookup,
  span : TrajectorySpan,
  now_ms : Int64,
) -> WaterfallRow {
  let effective_end = match span.ended_at_ms {
    Some(end) => end
    None => now_ms
  }
  let start = lookup.position(span.started_at_ms)
  let end = lookup.position(effective_end)
  let end = if end < start { start } else { end }
  let length = lookup.axis.length_ms.to_double()
  let left = start.to_double() / length * 100.0
  let raw_width = (end - start).to_double() / length * 100.0
  let width_percent = clamp_percent(
    if raw_width < MinBarPercent {
      MinBarPercent
    } else {
      raw_width
    },
  )
  let raw_left = clamp_percent(left)
  let left_percent = if raw_left + width_percent > 100.0 {
    clamp_percent(100.0 - width_percent)
  } else {
    raw_left
  }
  {
    span,
    left_percent,
    width_percent,
    duration_ms: span.duration_ms(now_ms),
    open_right_edge: span.ended_at_ms is None,
  }
}

///|
/// Lay one span out on an axis.
///
/// Both edges go through the same mapping, so a bar that spans a collapsed gap
/// stays one bar; the gap only makes it thinner than its wall-clock duration
/// suggests, and the duration printed beside it is the real one.
pub fn layout_span_on(
  axis : TimeAxis,
  span : TrajectorySpan,
  now_ms : Int64,
) -> WaterfallRow {
  layout_span_with(AxisLookup::new(axis), span, now_ms)
}

///|
/// Lay out every span of a trace on an already built axis, in tree pre-order.
pub fn layout_trajectory_on(
  axis : TimeAxis,
  trajectory : Trajectory,
  now_ms : Int64,
) -> Array[WaterfallRow] {
  let lookup = AxisLookup::new(axis)
  [
    for span in trajectory.spans => layout_span_with(lookup, span, now_ms)
  ]
}

///|
/// Lay out every span of a trace, in the order they arrived (which is tree
/// pre-order, so rows can be rendered top to bottom).
pub fn layout_trajectory(
  trajectory : Trajectory,
  now_ms : Int64,
  compress~ : Bool = true,
) -> Array[WaterfallRow] {
  let axis = time_axis(
    trajectory.spans,
    trajectory.t0_ms,
    trajectory.t_end_ms,
    now_ms,
    compress~,
  )
  layout_trajectory_on(axis, trajectory, now_ms)
}

///|
/// The axis a trace is drawn on, for a renderer that wants to show the scale
/// itself: where work sits, and how long each folded idle stretch really was.
pub fn axis_of(
  trajectory : Trajectory,
  now_ms : Int64,
  compress~ : Bool = true,
) -> TimeAxis {
  time_axis(
    trajectory.spans,
    trajectory.t0_ms,
    trajectory.t_end_ms,
    now_ms,
    compress~,
  )
}

///|
/// One column of the activity strip: how many calls of each kind *started* in
/// this slice of the axis, and how many steps in it failed.
///
/// The strip is drawn on the same axis as the rows, so a spike sits directly
/// above the steps that caused it, and a folded idle stretch collapses the same
/// way it does in the waterfall.
#derive(Eq)
pub(all) struct ActivityBucket {
  llm : Int32
  tool : Int32
  failed : Int32
}

///|
/// Calls per slice of an already built axis.
pub fn activity_on(
  axis : TimeAxis,
  trajectory : Trajectory,
  buckets~ : Int32 = 60,
) -> Array[ActivityBucket] {
  let count = if buckets > 0 { buckets } else { 1 }
  let out : Array[ActivityBucket] = []
  for _ in 0..<count {
    out.push({ llm: 0, tool: 0, failed: 0, })
  }
  let lookup = AxisLookup::new(axis)
  let length = if axis.length_ms > 0L { axis.length_ms } else { 1L }
  for span in trajectory.spans {
    if span.kind is Run || span.kind is Turn {
      continue
    }
    if axis.segments.length() > 0 {
      let win_start = axis.segments[0].0
      let win_end = axis.segments[axis.segments.length() - 1].1
      let span_end = span.ended_at_ms.unwrap_or(win_end)
      if span_end < win_start || span.started_at_ms > win_end {
        continue
      }
    }
    let position = lookup.position(span.started_at_ms)
    let raw = (position * count.to_int64() / length).to_int()
    let index = if raw < 0 { 0 } else if raw >= count { count - 1 } else { raw }
    let bucket = out[index]
    let is_tool = span.kind is (ToolExec | WorkflowScript | PtcToolCall)
    out[index] = {
      llm: if span.kind is LlmCall {
        bucket.llm + 1
      } else {
        bucket.llm
      },
      tool: if is_tool {
        bucket.tool + 1
      } else {
        bucket.tool
      },
      failed: if span.status is Failed {
        bucket.failed + 1
      } else {
        bucket.failed
      },
    }
  }
  out
}

///|
/// Calls per slice of the axis.
///
/// Envelopes (`Run`, `Turn`) are not calls, so they never contribute; a failed
/// step counts in `failed` whatever kind it is, which is what makes the red
/// marks line up with the coloured bars below.
pub fn activity_of(
  trajectory : Trajectory,
  now_ms : Int64,
  buckets~ : Int32 = 60,
  compress~ : Bool = true,
) -> Array[ActivityBucket] {
  let axis = time_axis(
    trajectory.spans,
    trajectory.t0_ms,
    trajectory.t_end_ms,
    now_ms,
    compress~,
  )
  activity_on(axis, trajectory, buckets~)
}

///|
/// One mark on a run's time scale: the wall-clock boundary it names and where
/// that boundary lands on the drawn axis.
#derive(Eq)
pub(all) struct AxisTick {
  at_ms : Int64
  axis_ms : Int64
  /// True when the boundary is midnight in the target timezone, so a reader
  /// gets a date rather than a clock time.
  is_day : Bool
}

///|
/// The span between time-scale marks for a run this long.
///
/// A run of seconds gets quarter-minute marks and a run of weeks one per week,
/// so the scale never hands a reader a pile of labels at the same pixel.
pub fn tick_step_ms(span_ms : Int64) -> Int64 {
  if span_ms <= 120_000L {
    15_000L
  } else if span_ms <= 1_200_000L {
    60_000L
  } else if span_ms <= 7_200_000L {
    900_000L
  } else if span_ms <= 43_200_000L {
    3_600_000L
  } else if span_ms <= 259_200_000L {
    21_600_000L
  } else if span_ms <= 1_209_600_000L {
    86_400_000L
  } else {
    604_800_000L
  }
}

///|
fn floor_mod(a : Int64, b : Int64) -> Int64 {
  let rem = a % b
  if rem < 0L {
    rem + b
  } else {
    rem
  }
}

///|
/// The boundaries a run's time scale labels, already placed on the axis.
///
/// Marks sit on round clock times, aligned to the step in the caller's
/// timezone (`tz_offset_ms`, defaulting to UTC), plus the moment each stretch
/// of work began: a night folded away leaves no round mark that survives, and
/// the reader still needs the clock there. A folded axis maps a whole idle
/// stretch onto one narrow slot, so a boundary inside a gap would pile onto
/// its neighbour; those are skipped, as is any mark that lands on the same axis
/// position as the one before it.
pub fn axis_ticks(
  axis : TimeAxis,
  t0_ms : Int64,
  t_end_ms : Int64,
  tz_offset_ms~ : Int64 = 0L,
  min_gap_ratio~ : Double = 0.0,
) -> Array[AxisTick] {
  let step = tick_step_ms(if t_end_ms > t0_ms { t_end_ms - t0_ms } else { 0L })
  let marks : Array[Int64] = []
  let local_t0 = t0_ms + tz_offset_ms
  let mut at = local_t0 - floor_mod(local_t0, step) + step - tz_offset_ms
  while at <= t_end_ms {
    if !in_folded_gap(axis, at) {
      marks.push(at)
    }
    at = at + step
  }
  for segment in axis.segments {
    marks.push(segment.0)
  }
  marks.sort()
  let lookup = AxisLookup::new(axis)
  let min_gap_ms = if min_gap_ratio > 0.0 && axis.length_ms > 0L {
    (axis.length_ms.to_double() * min_gap_ratio).to_int64()
  } else {
    0L
  }
  let ticks : Array[AxisTick] = []
  let mut last = -1L
  for mark in marks {
    let position = lookup.position(mark)
    if position <= last {
      continue
    }
    let is_day = floor_mod(mark + tz_offset_ms, 86_400_000L) == 0L
    if min_gap_ms > 0L {
      match ticks.last() {
        Some(prev) if position - prev.axis_ms < min_gap_ms => {
          // Prefer a day boundary over a regular clock mark if they collide,
          // otherwise skip the crowded mark so labels never pile up.
          if is_day && !prev.is_day {
            ticks[ticks.length() - 1] = {
              at_ms: mark,
              axis_ms: position,
              is_day,
            }
            last = position
          }
          continue
        }
        _ => ()
      }
    }
    ticks.push({ at_ms: mark, axis_ms: position, is_day, })
    last = position
  }
  ticks
}

///|
/// Whether an instant was folded away on this axis: strictly inside an idle
/// stretch the axis compressed, so nothing is drawn there.
fn in_folded_gap(axis : TimeAxis, ms : Int64) -> Bool {
  let gaps = axis.gaps
  let mut lo = 0
  let mut hi = gaps.length()
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    if gaps[mid].1 <= ms {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  lo < gaps.length() && ms > gaps[lo].0 && ms < gaps[lo].1
}
