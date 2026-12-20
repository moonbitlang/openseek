// ---- tool results folded into their calls ----------------------------------

///|
/// A tool result drawn inside the row of the call that produced it, instead of
/// as a card of its own. Only a call that forms an unambiguous pair with its
/// result (it has a `call N` tag) folds; orphan results and results whose id is
/// duplicated keep their own card.
///
/// `shown` is the durable result the view trusts for the call's status (raw
/// view: always; model view: see `model_shown_result`). `None` means the model
/// view only knows the projected text, so the row stays unflagged.
priv struct FoldedResult {
  shown : @agent_session.ToolResult?
  text : String
  images : Int32
  /// The `↳ subagent` link a sub-run result carries, shown on the call's row.
  chip : @html.Html
  body : Array[@html.Html]
  duration_ms : Int64?
}

///|
/// How a folded result reads at a glance.
priv enum ResultStatus {
  Succeeded
  Failed
  BuildFailed
  RunFailed
  Unknown
}

///|
fn FoldedResult::status(self : FoldedResult) -> ResultStatus {
  match self.shown {
    None => Unknown
    Some(result) if !result.is_error() => Succeeded
    Some(result) if result_is_build_failed(result) => BuildFailed
    Some(result) if result.brief() is Some("mbtx run") => RunFailed
    Some(_) => Failed
  }
}

///|
/// Raw view: every paired durable result, keyed by call id.
fn raw_folded_results(
  session : @agent_session.Session,
  tags : Map[String, Int32],
  subrun : SubrunView,
) -> Map[String, FoldedResult] {
  let durations = call_durations(session)
  let folded : Map[String, FoldedResult] = Map([])
  for event in session.events() {
    guard event.item() is Tool(result) && tags.contains(result.tool_call_id()) else {
      continue
    }
    let content = result.content()
    let child_id = subrun_child_id(result, subrun.parent)
    let body : Array[@html.Html] = [
      ..if content.is_text_only() {
        [tool_result_content(Some(result), content.text())]
      } else {
        model_content_view(content)
      },
      ..if child_id is Some(id) && subrun.children.get(id) is Some(child) {
        [subrun_transcript(child)]
      },
    ]
    folded.set(result.tool_call_id(), {
      shown: Some(result),
      // Text split by an image reads as separate lines, not one run-on line.
      text: if content.is_text_only() {
        content.text()
      } else {
        content
        .iter()
        .filter_map(part => if part is Text(text) { Some(text) } else { None })
        .collect()
        .join("\n")
      },
      images: content.iter().count_if(part => part is Image(_)),
      chip: child_id.map_or(@html.nothing, subrun_chip),
      body,
      duration_ms: durations.get(result.tool_call_id()),
    })
  }
  folded
}

///|
/// Model view: every paired projected tool message, keyed by call id. The
/// status comes only from a durable result the projection really showed.
fn model_folded_results(
  session : @agent_session.Session,
  messages : Array[@deepseek.ChatMessage],
  tool_results : Map[String, @agent_session.ToolResult],
  tags : Map[String, Int32],
  subrun : SubrunView,
) -> Map[String, FoldedResult] {
  let durations = call_durations(session)
  let folded : Map[String, FoldedResult] = Map([])
  for message in messages {
    guard message.role is Tool(id) && tags.contains(id) else { continue }
    let shown = model_shown_result(message, tool_results)
    // Chip only, no nested transcript: the model view shows what the model
    // was fed, and the child's transcript never was.
    let chip = match shown {
      Some(result) =>
        subrun_child_id(result, subrun.parent).map_or(
          @html.nothing, subrun_chip,
        )
      None => @html.nothing
    }
    let body : Array[@html.Html] = [
      ..if message.content.is_text_only() {
        [tool_result_content(shown, message.content.text())]
      } else {
        request_content_view(message.content)
      },
    ]
    folded.set(id, {
      shown,
      text: if message.content.is_text_only() {
        message.content.text()
      } else {
        message.content
        .iter()
        .filter_map(part => if part is Text(text) { Some(text) } else { None })
        .collect()
        .join("\n")
      },
      images: message.content
      .iter()
      .count_if(part => part is (ImageUrl(_) | File(_))),
      chip,
      body,
      duration_ms: if shown is Some(_) {
        durations.get(id)
      } else {
        None
      },
    })
  }
  folded
}

///|
/// Wall time from the assistant event that issued each call to the event that
/// recorded its result, for ids that occur once on each side.
fn call_durations(session : @agent_session.Session) -> Map[String, Int64] {
  let issued : Map[String, Int64] = Map([])
  let seen_calls = occurrence_counts(
    session
    .events()
    .iter()
    .flat_map(event => {
      match event.item() {
        Assistant(message) => message.tool_calls().iter().map(call => call.id)
        _ => Iter::empty()
      }
    })
    .collect(),
  )
  let durations : Map[String, Int64] = Map([])
  let seen_results : Map[String, Unit] = Map([])
  for event in session.events() {
    match event.item() {
      Assistant(message) =>
        for call in message.tool_calls() {
          issued.set(call.id, event.unix_ms())
        }
      Tool(result) => {
        let id = result.tool_call_id()
        if seen_results.contains(id) {
          durations.remove(id)
          continue
        }
        seen_results.set(id, ())
        if seen_calls.get(id) is Some(1) &&
          issued.get(id) is Some(start) &&
          start > 0 &&
          event.unix_ms() >= start {
          durations.set(id, event.unix_ms() - start)
        }
      }
      _ => ()
    }
  }
  durations
}

///|
/// The folded row's status mark. A screen reader hears the word; the glyph and
/// colour are for the eye.
fn result_status_mark(status : ResultStatus) -> @html.Html {
  let (cls, glyph, word) = match status {
    Succeeded => ("result-status result-ok", "✓", "succeeded")
    Failed => ("result-status result-failed", "✗", "failed")
    BuildFailed => ("result-status result-build-failed", "✗", "build failed")
    RunFailed => ("result-status result-failed", "✗", "runtime error")
    Unknown => return @html.nothing
  }
  @html.span(
    class=cls,
    title=word,
    attrs=@html.Attrs::build().role("img").aria_label(word),
    glyph,
  )
}

///|
/// The stage word an mbtx failure shows on its row, with the exit status the
/// result reported (`build error · exit 1`).
fn result_stage_chip(status : ResultStatus, text : String) -> @html.Html {
  let (cls, word) = match status {
    BuildFailed => ("tool-stage tool-stage-build", "build error")
    RunFailed => ("tool-stage tool-stage-run", "runtime error")
    _ => return @html.nothing
  }
  let label = match mbtx_failure_status(text) {
    Some(exit) => "\{word} · \{exit}"
    None => word
  }
  @html.span(class=cls) <| " \{label}"
}

///|
/// The one-line outcome a folded row shows after the call's description: the
/// tool's own brief when it says something the row does not already, else the
/// first meaningful line of the output, else how many images came back. The
/// flag says the outline is that image count, so the meta does not repeat it.
fn result_outline(
  call : @deepseek.ToolCall,
  folded : FoldedResult,
  brief : String?,
) -> (String?, Bool) {
  let informative = match brief {
    Some(text) =>
      !text.is_blank() &&
      text != call.name &&
      text != "mbtx build" &&
      text != "mbtx run" &&
      !(mbtx_description(call) is Some(description) &&
      description.trim() == text.trim())
    None => false
  }
  let brief = brief.map(text => truncate(text, 140))
  let status = folded.status()
  if informative && !(folded.shown is Some(result) && result.is_error()) {
    return (brief, false)
  }
  match result_headline(folded.text, status) {
    // A generic failure keeps the brief that tells two such calls apart (two
    // searches timing out the same way), followed by what went wrong.
    Some(line) if informative && status is Failed =>
      (brief.map(text => truncate("\{text} — \{line}", 140)), false)
    Some(line) => (Some(line), false)
    None if folded.images > 0 =>
      (Some("\{folded.images} image\{plural(folded.images)}"), true)
    None => (if informative { brief } else { None }, false)
  }
}

///|
/// Size and timing for the right of a folded row: `35 lines · 2.1s`.
fn result_meta(folded : FoldedResult, images_in_outline~ : Bool) -> String {
  let parts : Array[String] = []
  let lines = output_line_count(folded.text)
  if lines > 1 {
    parts.push("\{lines} lines")
  }
  if folded.images > 0 && !images_in_outline {
    parts.push("\{folded.images} image\{plural(folded.images)}")
  }
  // A host tool answers in milliseconds; `0.0s` would only be noise.
  if folded.duration_ms is Some(ms) && ms >= 100 {
    parts.push(format_span_total_seconds(ms))
  }
  parts.join(" · ")
}

///|
/// Lines of output the reader would scroll through, ignoring trailing blanks.
fn output_line_count(text : String) -> Int32 {
  let trimmed = text.trim_end(chars=" \t\r\n")
  if trimmed.is_empty() {
    return 0
  }
  let mut count = 1
  for char in trimmed {
    if char == '\n' {
      count += 1
    }
  }
  count
}

///|
/// Whether a line carries any text a reader would want: a letter or digit in
/// any script, rather than only punctuation, `{`, or box drawing (`───╯`).
fn has_words(line : StringView) -> Bool {
  line
  .iter()
  .any(c => {
    c is ('a'..<='z' | 'A'..<='Z' | '0'..<='9') ||
    (c.to_int() > 0x7F && !(c.to_int() is (0x2500..<=0x259F)))
  })
}

///|
/// The first line of tool output worth reading in a folded row. Skips the
/// wrapper mbtx adds (`Script saved at …`, its stage markers,
/// `<system>…</system>` footers), compiler warnings a run carries ahead of its
/// report, and names the file a read workflow printed.
///
/// Only a failure that can be a compile error (`BuildFailed`, or a generic
/// `Failed`) searches the whole output for one, and then the first error's
/// message wins with a count of the rest. A runtime failure reads its report
/// from mbtx's header on, so neither the build's warnings nor diagnostic-shaped
/// program output stand in for what went wrong; any other output is read only
/// up to its first meaningful line.
fn result_headline(text : String, status : ResultStatus) -> String? {
  if status is (BuildFailed | Failed) &&
    first_error_headline(text) is Some(headline) {
    return Some(headline)
  }
  let from = match status {
    RunFailed => mbtx_report_header(text).map_or(0, header => header.0)
    _ => 0
  }
  let mut index = 0
  let mut in_warning = false
  for raw in text.split("\n") {
    index += 1
    if index <= from {
      continue
    }
    let line = raw.trim()
    // A requested warning is an ariadne block: its head, then gutter lines.
    if line.has_prefix("Warning: [") {
      in_warning = true
      continue
    }
    if in_warning && (line.is_empty() || is_diagnostic_gutter(line)) {
      continue
    }
    in_warning = false
    if !has_words(line) ||
      line.has_prefix("Script saved at ") ||
      line.has_prefix("[mbtx: ") ||
      // `mbtx: the BUILD failed (exit 1) with no output …` repeats the stage
      // chip; `mbtx: program exited 0 with no output` is kept.
      (line.has_prefix("mbtx: ") && line.contains("failed (")) ||
      (line.has_prefix("<system>") && line.has_suffix("</system>")) {
      continue
    }
    if line is [.. "=== \"", .. path, .. "\" ==="] && has_words(path) {
      return Some(truncate(path.to_owned(), 140))
    }
    return Some(truncate(line.to_owned(), 140))
  }
  None
}

///|
/// The first compiler error's code and message, with how many more follow:
/// `[4015] Type mismatch (+2 more)`.
fn first_error_headline(text : String) -> String? {
  let lines : Array[StringView] = text.split("\n").collect()
  let mut errors = 0
  let mut first_error : Int32? = None
  for index, raw in lines {
    if raw.trim().has_prefix("Error: [") {
      errors += 1
      if first_error is None {
        first_error = Some(index)
      }
    }
  }
  guard first_error is Some(index) else { return None }
  let line = lines[index].trim()
  let code = line["Error: ".length():].to_owned()
  let message = diagnostic_message(lines, index + 1).unwrap_or("")
  let more = if errors > 1 { " (+\{errors - 1} more)" } else { "" }
  Some(truncate("\{code} \{message}".trim().to_owned(), 140) + more)
}

///|
/// Whether a trimmed line belongs to the body of an ariadne diagnostic: its
/// frame (`╭─[ … ]`, `│`, `───╯`) or a numbered source line (`8 │ let x`).
fn is_diagnostic_gutter(line : StringView) -> Bool {
  match line {
    ['╭' | '│' | '┆' | '┊' | '─' | '╰' | '├', ..] => true
    ['0'..<='9', ..] => line.contains("│")
    _ => false
  }
}

///|
/// The status line mbtx writes ahead of a run's or build's report, with its
/// line index: the first line it wrote itself (`[mbtx: …` or `mbtx: …`).
/// Compiler notes may come before it; the program's own output comes after,
/// so a marker the program printed is never taken for mbtx's.
fn mbtx_report_header(text : String) -> (Int32, StringView)? {
  let mut index = 0
  for raw in text.split("\n") {
    let line = raw.trim()
    if line.has_prefix("[mbtx: ") || line.has_prefix("mbtx: ") {
      return Some((index, line))
    }
    index += 1
  }
  None
}

///|
/// The message an ariadne-style diagnostic block draws under its caret line
/// (`│   ╰─── Type Mismatch`), searched from `start` up to the next
/// diagnostic. Only gutter lines count, so neither a quoted source line that
/// happens to hold `╰` nor a multi-line span's `╰─▶` end marker is read as
/// the message.
fn diagnostic_message(lines : Array[StringView], start : Int32) -> String? {
  for index in start..<lines.length() {
    let line = lines[index].trim()
    if line.has_prefix("Error: [") || line.has_prefix("Warning: [") {
      return None
    }
    guard line is [.. "│", .. rest] else { continue }
    let rest = rest.trim_start(chars=" │┆┊")
    guard rest is [.. "╰", .. tail] else { continue }
    let message = tail.trim_start(chars="─ ").trim()
    if !message.is_empty() && !message.has_prefix("▶") {
      return Some(message.to_owned())
    }
  }
  None
}

///|
/// The exit status mbtx's report header gives — `exit 1` from
/// `[mbtx: BUILD failed (exit 1) — …]` or `[mbtx: run failed (exit 2) at …]`.
/// Only the header is read: a timeout's header has no status, and whatever
/// the program printed below it is not the outer process's exit.
fn mbtx_failure_status(text : String) -> String? {
  guard mbtx_report_header(text) is Some((_, line)) else { return None }
  guard line.find("failed (") is Some(open) else { return None }
  let rest = line[open + "failed (".length():]
  guard rest.find(")") is Some(close) && close > 0 else { return None }
  Some(rest[:close].to_owned())
}

///|
test "result_headline skips the mbtx wrapper and reads the first error" {
  let build =
    #|Script saved at scratch/fetch.mbtx. For subsequent runs, call mbtx with {} and omit source.
    #|
    #|[mbtx: BUILD failed (exit 1) — the program never ran; the output below is the build's]
    #|Error: [4015]
    #|    ╭─[ source:8:37 ]
    #|    │
    #|  8 │   for (i, line) in text.split("\n").enumerate() {
    #|    │                                     ────┬────
    #|    │                                         ╰────── Type Iter[StringView] has no method enumerate.
    #|────╯
    #|Error: [4015]
    #|    ╭─[ source:9:13 ]
    #|    │                ╰── Type _/0 has no method contains.
  assert_eq(
    result_headline(build, BuildFailed),
    Some("[4015] Type Iter[StringView] has no method enumerate. (+1 more)"),
  )
  assert_eq(mbtx_failure_status(build), Some("exit 1"))
}

///|
test "result_headline names a read workflow's file and skips footers" {
  let read =
    #|=== "/skills/typst/SKILL.md" ===
    #| 1 |---
    #|<system>start_line=1 shown_lines=35 total_lines=35 truncated=false</system>
  assert_eq(result_headline(read, Succeeded), Some("/skills/typst/SKILL.md"))
  let run =
    #|[mbtx: run failed (exit 1) at RUNTIME — the build succeeded; this failure is from the run, not the build]
    #|@fs.kind(): "assets": No such file or directory
  assert_eq(
    result_headline(run, RunFailed),
    Some("@fs.kind(): \"assets\": No such file or directory"),
  )
  assert_eq(mbtx_failure_status(run), Some("exit 1"))
  assert_eq(result_headline("\n  \n", Succeeded), None)
  // Neither a degenerate heading nor text outside ASCII trips it up.
  assert_eq(result_headline("=== \" ===\nok", Succeeded), Some("ok"))
  assert_eq(
    result_headline("───╯\n渲染完成", Succeeded),
    Some("渲染完成"),
  )
  assert_eq(
    result_headline(
      "mbtx: the BUILD failed (exit 255) with no output — the program never ran",
      BuildFailed,
    ),
    None,
  )
  assert_eq(
    result_headline("{\n  \"slides\": 10\n}", Succeeded),
    Some("\"slides\": 10"),
  )
  assert_eq(mbtx_failure_status("plain output"), None)
}

///|
test "result_headline prefers the first error over earlier warnings" {
  let build =
    #|Warning: [0001]
    #|   ╭─[ source:3:7 ]
    #|   │
    #| 3 │   let unused = 1
    #|   │       ───┬──
    #|   │          ╰──── Warning: Unused variable 'unused'
    #|───╯
    #|Error: [4021]
    #|    ╭─[ source:9:3 ]
    #|    │
    #|  9 │ ╭─▶   match x {
    #| 12 │ ├─▶   }
    #|    │ │
    #|    │ ╰─────── The value identifier x is unbound.
  assert_eq(
    result_headline(build, BuildFailed),
    Some("[4021] The value identifier x is unbound."),
  )
}

///|
test "a runtime failure reads mbtx's report, not the build's warnings" {
  let timeout =
    #|Warning: [0001]
    #|   ╭─[ source:3:7 ]
    #| 3 │   let unused = 1
    #|   │          ╰──── Warning: Unused variable 'unused'
    #|───╯
    #|mbtx: timed out after 30s and was cancelled — the build had already succeeded
    #|[partial output before the timeout]
    #|[mbtx: BUILD failed (exit 1) — the program never ran; the output below is the build's]
  assert_eq(
    result_headline(timeout, RunFailed),
    Some(
      "mbtx: timed out after 30s and was cancelled — the build had already succeeded",
    ),
  )
  // The marker the program printed is not the outer process's exit.
  assert_eq(mbtx_failure_status(timeout), None)
  // A successful run with requested warnings reads past them to its output.
  let warned =
    #|Warning: [0001]
    #|   ╭─[ source:3:7 ]
    #| 3 │   let unused = 1
    #|───╯
    #|42
  assert_eq(result_headline(warned, Succeeded), Some("42"))
  // Diagnostic-shaped program output does not override a successful run's
  // first line.
  assert_eq(
    result_headline("checked 3 files\nError: [1234] from a fixture", Succeeded),
    Some("checked 3 files"),
  )
}

///|
test "output_line_count ignores trailing blank lines" {
  assert_eq(output_line_count(""), 0)
  assert_eq(output_line_count("one\n"), 1)
  assert_eq(output_line_count("one\ntwo\n\n"), 2)
}
