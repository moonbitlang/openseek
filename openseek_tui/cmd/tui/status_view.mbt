///|
/// A status-bar field: its text and the style it is shown in. Empty-text
/// segments are skipped so absent fields (e.g. usage before the first response)
/// leave no dangling separator.
priv struct Segment {
  text : String
  style : @style.Style
}

///|
fn format_status_segments(segments : Array[Segment]) -> @doc.Text {
  let spans : Array[@doc.Span] = []
  for segment in segments {
    if segment.text.length() > 0 {
      if spans.length() > 0 {
        spans.push(Span(DisplayText(" · "), style=@style.dim))
      }
      spans.push(Span(DisplayText(segment.text), style=segment.style))
    }
  }
  Text(spans)
}

///|
fn format_usage_segment(usage : @event.UsageInfo?) -> String {
  match usage {
    None => ""
    Some(usage) => "tokens \{usage.total_tokens}"
  }
}

///|
fn status_segments(state : State) -> Array[Segment] {
  [
    {
      text: state.config.model.to_string(),
      style: Style(foreground=Basic(Yellow)),
    },
    // The loop slot sits ahead of the variable-length fields: the status line
    // clips at the terminal width from the right, so a long cwd must not be
    // able to push an armed loop's countdown out of view.
    {
      text: loop_segment_text(state.schedule),
      style: Style(foreground=Basic(Blue)),
    },
    // Ahead of the cwd for the same reason: what Ctrl-C would stop must stay
    // in view.
    {
      text: commands_segment_text(state.commands),
      style: Style(foreground=Basic(Cyan)),
    },
    { text: state.config.cwd, style: Style(foreground=Basic(Green)), },
    {
      text: format_usage_segment(state.usage),
      style: Style(foreground=Basic(Magenta)),
    },
  ]
}

///|
/// The `!` slot on the status bar: the command that is running, or how many
/// are, and empty when none is. Without it nothing on screen would say that a
/// command is still out while a turn has the activity row — or that Ctrl-C
/// will stop something rather than quit.
fn commands_segment_text(commands : Array[ShellCommand]) -> String {
  match commands {
    [] => ""
    [shell] => "$ \{collapse_preview_whitespace(shell.command)}"
    _ => "$ ×\{commands.length()}"
  }
}

///|
/// The `/loop` slot on the status bar: a live countdown while armed, its
/// state while it cannot count ("paused", "running" during its own fire,
/// "due" while deferred behind other activity), and empty — vanishing like
/// an absent usage segment — when no loop is armed.
fn loop_segment_text(schedule : Schedule?) -> String {
  match schedule {
    None => ""
    Some(schedule) =>
      if schedule.fired_run_id is Some(_) {
        "⟳ running"
      } else if schedule.paused {
        "⟳ paused"
      } else if schedule.remaining_secs == 0 {
        "⟳ due"
      } else {
        "⟳ \{format_elapsed_compact(schedule.remaining_secs.to_int64())}"
      }
  }
}

///|
fn format_two_digits(value : Int64) -> String {
  value.to_string().pad_start(2, '0')
}

///|
fn format_elapsed_compact(elapsed_seconds : Int64) -> String {
  if elapsed_seconds < 60L {
    "\{elapsed_seconds}s"
  } else if elapsed_seconds < 3600L {
    let minutes = elapsed_seconds / 60L
    let seconds = elapsed_seconds % 60L
    "\{minutes}m \{format_two_digits(seconds)}s"
  } else {
    let hours = elapsed_seconds / 3600L
    let minutes = elapsed_seconds % 3600L / 60L
    let seconds = elapsed_seconds % 60L
    "\{hours}h \{format_two_digits(minutes)}m \{format_two_digits(seconds)}s"
  }
}

///|
fn elapsed_seconds(started_ms : Int64, now_ms : Int64) -> Int64 {
  (now_ms - started_ms).max(0L) / 1000L
}

///|
/// Columns of the activity row not available to the label or preview: the
/// composer indent the renderer prepends (2) and one column of slack so the
/// preview's newest characters are never cut by the renderer's own width
/// clip, which keeps the line's *front* — the oldest text — on overflow.
const ActivityChromeColumns : Int32 = 3

///|
/// Most columns the pending-steer acknowledgment may take on the activity
/// row, so it never starves the streaming preview it shares the line with.
const SteerSegmentMaxColumns : Int32 = 44

///|
/// The acknowledgment that steering input was sent and awaits its step
/// boundary: ` · steering: <tail of the latest text>` (with a count when
/// several are in flight). This is the only feedback between pressing Enter
/// and the transcript echo — which during a long tool call can be many
/// seconds — so without it a steer reads as an eaten keystroke. It takes at
/// most `max_columns`, keeping the newest characters of the steer.
fn pending_steer_segment(
  steers : Array[String],
  max_columns~ : Int32 = SteerSegmentMaxColumns,
) -> Array[@doc.Span] {
  guard steers is [.., latest_steer] else { return [] }
  let label = if steers.length() > 1 {
    " · steering ×\{steers.length()}: "
  } else {
    " · steering: "
  }
  let latest = collapse_preview_whitespace(latest_steer)
  let budget = max_columns.min(SteerSegmentMaxColumns) -
    @displaytext.DisplayText(label).width()
  [
    Span(DisplayText(label), style=@style.dim),
    Span(DisplayText(tail_columns(latest, budget.max(8))), style=@style.dim),
  ]
}

///|
/// A streaming activity line: the dim `label` followed by the tail of `text`
/// clipped to the columns the label (and any pending-steer acknowledgment)
/// leaves free, so the newest characters always fit the row.
fn streaming_activity_spans(
  label : String,
  text : String,
  cols~ : Int32,
  reserved~ : Int32,
) -> Array[@doc.Span] {
  let budget = cols -
    ActivityChromeColumns -
    reserved -
    @displaytext.DisplayText(label).width()
  let preview = tail_columns(text, budget.max(16))
  [Span(DisplayText(label), style=@style.dim), @doc.Span::plain(preview)]
}

///|
/// The activity row while the model reasons: `✻ Thinking (12s)`, with no
/// reasoning text. The `✻` blinks by toggling with a blank on each elapsed
/// second; the 1 s `Tick` redraws the row as the timer advances, so the blink
/// needs no terminal support (SGR 5 is ignored by many terminals) and keeps
/// time with the counter beside it.
fn thinking_activity_spans(elapsed_secs : Int64) -> Array[@doc.Span] {
  let marker = if elapsed_secs % 2L == 0L { "✻ " } else { "  " }
  [
    @doc.Span::plain(marker),
    @doc.Span::plain("Thinking"),
    Span(
      DisplayText(" (\{format_elapsed_compact(elapsed_secs)})"),
      style=@style.dim,
    ),
  ]
}

///|
/// Columns `thinking_activity_spans` takes: the marker and its blank take
/// the same width, so only the timer varies.
fn thinking_activity_width(elapsed_secs : Int64) -> Int32 {
  @displaytext.DisplayText(
    "✻ Thinking (\{format_elapsed_compact(elapsed_secs)})",
  ).width()
}

///|
fn format_activity_text(state : State, cols~ : Int32) -> @doc.Text? {
  let started_ms = match state.run {
    // No turn has the row. A `!` command that is running takes it, so the
    // screen shows that something is — and for how long.
    Idle => {
      guard state.commands is [shell, ..] else { return None }
      let elapsed = format_elapsed_compact(
        elapsed_seconds(shell.started_ms, @env.now().reinterpret_as_int64()),
      )
      return Some(
        Text([
          @doc.Span::plain("Running"),
          Span(DisplayText(" (\{elapsed})"), style=@style.dim),
        ]),
      )
    }
    Running(started_ms) | Interrupting(started_ms) => started_ms
  }
  let steer_segment = pending_steer_segment(state.pending_steers)
  // The acknowledgment sits at the row's end, where the renderer clips on
  // overflow — so the preview must cede exactly its width to keep it
  // visible.
  let reserved = if steer_segment.length() > 0 {
    SteerSegmentMaxColumns
  } else {
    0
  }
  let now_ms = @env.now().reinterpret_as_int64()
  match state.streaming_preview {
    Some(Reasoning) => {
      let thinking_started_ms = match state.thinking_span {
        Some(span) => span.started_ms
        None => started_ms
      }
      let thinking_secs = elapsed_seconds(thinking_started_ms, now_ms)
      let spans = thinking_activity_spans(thinking_secs)
      // The row is short, so the acknowledgment needs no reservation — only
      // to fit what the timer leaves on a narrow terminal, where the
      // renderer would otherwise cut the steer's newest characters.
      let steer_segment = pending_steer_segment(
        state.pending_steers,
        max_columns=cols -
          ActivityChromeColumns -
          thinking_activity_width(thinking_secs),
      )
      return Some(Text(spans + steer_segment))
    }
    Some(Response(text)) if !text.is_blank() => {
      let spans = streaming_activity_spans("Streaming ", text, cols~, reserved~)
      return Some(Text(spans + steer_segment))
    }
    _ => ()
  }
  let elapsed = format_elapsed_compact(elapsed_seconds(started_ms, now_ms))
  let spans : Array[@doc.Span] = [
    @doc.Span::plain("Working"),
    Span(DisplayText(" (\{elapsed})"), style=@style.dim),
  ]
  Some(Text(spans + steer_segment))
}

///|
/// Whether two rows or items would draw the same: same text, same styles.
/// `@doc.Text` and transcript items expose no plain-text view outside the
/// `tui` packages, so tests compare their debug forms. A test seam.
fn draws_same(actual : &Debug, expected : &Debug) -> Bool {
  @debug.to_string(actual) == @debug.to_string(expected)
}

///|
/// The thinking row `thinking_activity_spans` should draw, spelled out. A
/// test seam.
fn expected_thinking_row(marker : String, elapsed : String) -> @doc.Text {
  Text([
    @doc.Span::plain(marker),
    @doc.Span::plain("Thinking"),
    Span(DisplayText(" (\{elapsed})"), style=@style.dim),
  ])
}

///|
/// The one-line `✻` thought entry, spelled out. A test seam.
fn expected_thought(title : String) -> @ui.TranscriptItem {
  Thought(ToolCall(@doc.dim_text(title)))
}

///|
async fn refresh_ui(ui : @ui.Ui, state : State) -> Unit {
  ui.set_live_view(
    status=format_status_segments(status_segments(state)),
    activity=format_activity_text(state, cols=ui.columns()),
    queued_inputs=state.queued,
  )
}

///|
test "a running shell command shows on the status bar and the idle activity row" {
  let state = drain_test_state()
  assert_eq(commands_segment_text(state.commands), "")
  assert_true(format_activity_text(state, cols=80) is None)
  let _ = update(state, UiInput(Steer(Command("make\ttest"))))
  // One command is named, on one line whatever it contains.
  assert_eq(commands_segment_text(state.commands), "$ make test")
  // With no turn to show, the activity row says a command is running.
  guard format_activity_text(state, cols=80) is Some(activity) else {
    fail("expected an activity row for the running command")
  }
  assert_true(activity.split_lines() is [_])
  let _ = update(state, UiInput(Steer(Command("sleep 5"))))
  assert_eq(commands_segment_text(state.commands), "$ ×2")
}

///|
/// The preview budget is measured from the actual label, not a fixed
/// reserve: label width + chrome columns + preview width never exceeds the
/// terminal width, and the kept text is the tail (newest characters).
test "streaming activity line fits the label and preview to the row" {
  let long = "\{String::make(300, 'x')} tail-end"
  let label = "Streaming "
  let cols = 60
  let line : @doc.Text = Text(
    streaming_activity_spans(label, long, cols~, reserved=0),
  )
  let rendered = line.split_lines()
  assert_eq(rendered.length(), 1)
  // Reconstruct the row's display width from its spans: label + preview.
  let label_width = @displaytext.DisplayText(label).width()
  let budget = cols - ActivityChromeColumns - label_width
  let preview = tail_columns(long, budget)
  assert_true(@displaytext.DisplayText(preview).width() <= budget)
  assert_true(preview.has_prefix("…"))
  assert_true(preview.has_suffix("tail-end"))
}

///|
test "streaming activity preview keeps a floor on absurdly narrow rows" {
  // Below the floor the preview clamps to 16 columns rather than vanishing,
  // matching the renderer's own too-small handling.
  let preview = tail_columns(String::make(100, 'y'), 16)
  assert_true(@displaytext.DisplayText(preview).width() <= 16)
  assert_true(preview.has_prefix("…"))
}

///|
test "thinking shows a blinking timer and none of the reasoning" {
  let state = drain_test_state()
  let _ = update(state, UiInput(Steer(Prompt("do it"))))
  let items : Array[@ui.TranscriptItem] = []
  append_items(
    state,
    { "event": "reasoning_delta", "content": "secret plan" },
    items,
  )
  let now_ms = @env.now().reinterpret_as_int64()
  // The last delta came 5 seconds ago; the live timer still counts on.
  state.thinking_span = Some({
    started_ms: now_ms - 12_000L,
    last_delta_ms: now_ms - 5_000L,
    answered: false,
  })
  guard format_activity_text(state, cols=80) is Some(activity) else {
    fail("expected a thinking activity row")
  }
  assert_true(draws_same(activity, expected_thinking_row("✻ ", "12s")))
  // The `✻` blinks with the seconds: shown on even ones, blank on odd ones,
  // in the same column so the label never shifts.
  assert_true(
    draws_same(
      @doc.Text(thinking_activity_spans(13L)),
      expected_thinking_row("  ", "13s"),
    ),
  )
  assert_true(
    draws_same(
      @doc.Text(thinking_activity_spans(74L)),
      expected_thinking_row("✻ ", "1m 14s"),
    ),
  )
  // A steer typed meanwhile is still acknowledged after the timer.
  let _ = update(state, UiInput(Steer(Prompt("use tabs"))))
  guard format_activity_text(state, cols=80) is Some(steered) else {
    fail("expected a thinking activity row")
  }
  assert_true(
    draws_same(
      steered,
      @doc.Text(
        thinking_activity_spans(12L) + pending_steer_segment(["use tabs"]),
      ),
    ),
  )
}

///|
test "on a narrow terminal the steer acknowledgment fits beside the timer" {
  let state = drain_test_state()
  let _ = update(state, UiInput(Steer(Prompt("do it"))))
  let items : Array[@ui.TranscriptItem] = []
  append_items(state, { "event": "reasoning_delta", "content": "hm" }, items)
  let now_ms = @env.now().reinterpret_as_int64()
  state.thinking_span = Some({
    started_ms: now_ms - 12_000L,
    last_delta_ms: now_ms,
    answered: false,
  })
  let _ = update(state, UiInput(Steer(Prompt("use the tabs please"))))
  // 40 columns: 3 of chrome and 16 of `✻ Thinking (12s)` leave 21, of which
  // the label takes 13 and the steer's newest characters the last 8.
  guard format_activity_text(state, cols=40) is Some(row) else {
    fail("expected a thinking activity row")
  }
  let tail = tail_columns("use the tabs please", 8)
  assert_true(tail.has_suffix("please"))
  assert_true(
    draws_same(
      row,
      @doc.Text(
        thinking_activity_spans(12L) +
        [
          Span(DisplayText(" · steering: "), style=@style.dim),
          Span(DisplayText(tail), style=@style.dim),
        ],
      ),
    ),
  )
}
