///|
fn disclosure_icon() -> @html.Html {
  @html.span(
    class="transcript-disclosure",
    attrs=@html.Attrs::build().aria_hidden("true"),
    @icons.icon(@icons.icon_chevron_right),
  )
}

///|
/// One provider response as the transcript shows it: its thought behind a
/// fold, its prose as a bubble, and every tool call on display as its own
/// one-line row (`tool_request_view`), expandable to that call's arguments and
/// output — in the order the model produced them, so a step that ran ten
/// tools reads as ten scannable rows after the narration that announced them.
/// Only reasoning stays behind a fold: a step that opens with a thought
/// carries the ordinal and commit instant on that fold's summary
/// ("#2 14:32:10 · Thought"), and a numbered step that goes straight to
/// tools puts the same columns on a plain heading line instead. The open
/// state of every disclosure is the browser's (`<details>`), so a reader's
/// toggle survives re-renders and the run growing while live.
///
/// The response still streaming renders through this same view (`live`), so
/// nothing shown live restyles when its durable event lands: the thought
/// stays plain text until it completes, and the prose bubble is marked
/// streaming until the commit replaces it.
///
/// Failures need no badge up here: a failed call's own row is visible and
/// carries its own literal `failed` marker. Its potentially large arguments
/// and output stay folded by default, like every other call.
fn assistant_view(
  locale~ : @i18n.Locale = English,
  on_open : (String) -> @cmd.Cmd,
  wait_labels~ : Map[Int32, String] = Map([]),
  prose? : String,
  reasoning? : String,
  calls~ : Array[@transcript.ToolCall] = [],
  sequence? : Int32,
  ts? : Double,
  step_label? : String,
  assistant_name~ : String = "OpenSeek",
  finished~ : Bool = false,
  live~ : Bool = false,
  reasoning_complete~ : Bool = true,
  subrun? : SubrunLink,
  fork? : @html.Html,
  artifact_view? : (@workspace_file_ref.WorkspaceFileRef) -> @html.Html,
  excerpt_view? : (@workspace_file_ref.FileExcerptRef) -> @html.Html,
) -> @html.Html {
  // The step ordinal is its own span so it can carry the accent and a fixed
  // numeral column, then the instant in a second fixed column: the run reads
  // as a table. The instant belongs beside the ordinal rather than out at the
  // row's right edge — the reason to show it at all is the gap to the step
  // above and below, and comparing a column is the eye's job only when
  // nothing variable-width sits between its entries and their anchor.
  let header : Array[@html.Html] = []
  let stamp = step_stamp(locale~, ts?)
  if step_label is Some(label) {
    header.push(@html.span(class="activity-step", label))
    // A real space, not a CSS margin, and only when the instant follows it: the
    // gap has to exist in the text as well, or the accessible name and anything
    // copied out of the row read "#1Committed 14:32:10".
    if stamp is Some(_) {
      header.push(@html.text(" "))
    }
  }
  if stamp is Some(stamp) {
    header.push(stamp)
  }
  // The header rides the thought fold's summary when the step opens with
  // reasoning, keeping the common step's one-line "#2 · Thought" lead. A step
  // that goes straight to tools gets a plain heading line instead: a call
  // row's summary belongs to that call alone. Prose alone carries no heading.
  let lead : Array[@html.Html] = []
  if reasoning is Some(text) {
    let thinking = live && !reasoning_complete
    let label = if thinking {
      ui(locale, ThinkingLabel)
    } else {
      ui(locale, ThoughtLabel)
    }
    let summary : Array[@html.Html] = []
    if header.is_empty() {
      // The separator introduces the label only when something precedes it:
      // a Codex thought with no ordinal and no stamp is the label alone.
      summary.push(@html.text(label))
    } else {
      summary.append(header)
      summary.push(@html.text(" · \{label}"))
    }
    let body = if thinking {
      // Do not parse an unfinished Markdown document on every provider token.
      // Newlines are preserved by CSS while fragments are still arriving.
      @html.div(
        class="msg-content activity-thinking activity-thinking-live",
        @html.text(text),
      )
    } else {
      @html.div(
        class="msg-content markdown moonbit-viewer-markdown-content activity-thinking",
        @markdown.markdown_nodes(locale~, text, open_file=on_open),
      )
    }
    lead.push(
      @html.details(class="activity", open=live, [
        @html.summary(class="transcript-summary-row", [
          disclosure_icon(),
          @html.span(class="ellipsis-label", summary),
        ]),
        @html.div(class="activity-body", [body]),
      ]),
    )
  } else if !header.is_empty() && !calls.is_empty() {
    lead.push(@html.div(class="activity-heading", header))
  }
  let work = if calls.is_empty() {
    None
  } else {
    Some(
      @html.div(
        class="activity-work",
        tool_run_views(locale~, calls, sequence?, subrun?, wait_labels~),
      ),
    )
  }
  // The prose bubble separates the thought from the work it announced; a
  // response without prose keeps both under one quiet guide line.
  let parts : Array[@html.Html] = []
  if prose is Some(text) {
    if !lead.is_empty() {
      parts.push(@html.div(class="activity-row", lead))
    }
    parts.push(
      assistant_message_view(
        artifact_view?,
        excerpt_view?,
        locale~,
        text,
        on_open,
        assistant_name,
        is_danger=false,
        completed_at?=if finished { ts } else { None },
        show_actions=finished,
        fork?,
        streaming=live,
      ),
    )
    if work is Some(work) {
      parts.push(@html.div(class="activity-row", [work]))
    }
  } else {
    if work is Some(work) {
      lead.push(work)
    }
    if !lead.is_empty() {
      parts.push(@html.div(class="activity-row", lead))
    }
  }
  @html.div(class="step", parts)
}

///|
/// A durable runtime notice — a goal marker, or an engine notice injected
/// between turns — as the compact completed-result row a tool result gets,
/// under the instant it committed. Never a numbered step: nothing in it is
/// the model's work.
fn notice_view(
  locale~ : @i18n.Locale = English,
  label : String,
  brief : String?,
  is_error : Bool,
  body : String?,
  ts? : Double,
  sequence? : Int32,
) -> @html.Html {
  let rows : Array[@html.Html] = []
  if step_stamp(locale~, ts?) is Some(stamp) {
    rows.push(@html.div(class="activity-heading", [stamp]))
  }
  let row = result_row_view(
    locale~,
    label,
    None,
    pending=false,
    is_error~,
    brief~,
    body.map(text => @deepseek.Content([Text(text)])),
    tool_call_tabs_key(label, sequence),
  )
  rows.push(@html.div(class="activity-work", { "notice": row }))
  @html.div(class="activity-row", rows)
}

///|
/// Render one response's tool calls. Several calls of one provider response
/// are a parallel burst: show every request first and every result after it,
/// exactly as the viz HTML renderer's Assistant card followed by result cards
/// makes a burst readable. A lone call — every Codex item, and a notice —
/// keeps its request beside its own result instead of implying concurrency.
fn tool_run_views(
  locale~ : @i18n.Locale = English,
  calls : Array[@transcript.ToolCall],
  sequence? : Int32,
  subrun? : SubrunLink,
  wait_labels~ : Map[Int32, String] = Map([]),
) -> Map[String, @html.Html] {
  let rows : Map[String, @html.Html] = Map([])
  let burst = calls.length() > 1 && calls.all(call => call.arguments is Some(_))
  if burst {
    for index, call in calls {
      rows[tool_run_row_key(call, index, "request")] = tool_request_view(
        locale~,
        call,
        sequence?,
        wait_label?=wait_labels.get(index),
      )
    }
    for index, call in calls {
      if tool_result_row_is_visible(call) {
        rows[tool_run_row_key(call, index, "result")] = tool_result_view(
          locale~,
          call,
          sequence?,
          subrun?,
        )
      }
    }
  } else {
    for index, call in calls {
      if call.arguments is Some(_) {
        rows[tool_run_row_key(call, index, "request")] = tool_request_view(
          locale~,
          call,
          sequence?,
          wait_label?=wait_labels.get(index),
        )
      }
      if tool_result_row_is_visible(call) {
        rows[tool_run_row_key(call, index, "result")] = tool_result_view(
          locale~,
          call,
          sequence?,
          subrun?,
        )
      }
    }
  }
  rows
}

///|
/// Stable VDOM identity for one side of a tool exchange. Results can arrive
/// after later calls are already visible, so keyed children keep browser-owned
/// disclosure and radio state attached to the same call instead of the same
/// array position. The index disambiguates malformed logs with duplicate ids;
/// call order itself is stable in the transcript projection.
fn tool_run_row_key(
  call : @transcript.ToolCall,
  index : Int32,
  side : String,
) -> String {
  "\{side}\u{0}\{call.call_id}\u{0}\{index}"
}

///|
/// What a sub-run tool card needs to offer its child transcript: the session
/// this card is being rendered under (an `sr-N` is only unique within its own
/// engine, so the child id cannot be derived without it), and the way to open
/// another session.
///
/// Absent for every transcript source that has no sub-runs, which is also what
/// keeps the chip out of the rendering tests that do not supply one.
priv struct SubrunLink {
  parent : String
  open : (String) -> @cmd.Cmd
}

///|
/// The chip linking a sub-run's tool card to the child's own transcript.
///
/// It leads the card body rather than sitting in the summary: a button
/// inside a `<summary>` would have to fight that element's toggle activation,
/// and the body keeps it beside the report it explains.
fn subrun_chip(
  locale~ : @i18n.Locale = English,
  child : String,
  open : (String) -> @cmd.Cmd,
) -> @html.Html {
  @html.div(class="tool-call-section", [
    @html.button(
      class="subrun-chip",
      type_="button",
      title=dynamic_text(locale, DOpenSubagent(child.to_string())),
      on_click=open(child),
      [
        @icons.icon(@icons.icon_indent),
        @html.text(ui(locale, SubagentTranscript)),
      ],
    ),
  ])
}

///|
/// A completed result always gets its own row, including an empty one. Codex
/// command items can also stream output while still in progress; surface that
/// stream immediately, with the row still labelled pending until the
/// completed item arrives.
fn tool_result_row_is_visible(call : @transcript.ToolCall) -> Bool {
  match call.outcome {
    Done(..) | Snapshot(..) => true
    Pending(output~) => output is Some(_)
  }
}

///|
/// One recorded tool request, always on display as its own row. Its brief is
/// the result-derived caption the viz renderer also promotes onto the call;
/// expanding reveals the arguments and background job identity. Failed calls carry a status
/// icon, while their separate result row owns the output and failure stage.
fn tool_request_view(
  locale~ : @i18n.Locale = English,
  call : @transcript.ToolCall,
  sequence? : Int32,
  wait_label? : String,
) -> @html.Html {
  guard call.arguments is Some(arguments) else { return @html.nothing }
  let name = call.name
  // A pending call has no result to be wrong about, and no brief yet.
  let (is_error, brief) = match call.outcome {
    Done(is_error~, brief~, ..) => (is_error, brief)
    Pending(..) => (false, None)
    Snapshot(..) => (false, Some(ui(locale, SnapshotLabel)))
  }
  // mbtx briefs a successful call with its description, which the label
  // below appends anyway; such a brief counts as none, so it shows once.
  let brief = match (brief, card_fields(arguments)) {
    (Some(text), Some(fields)) if name == "mbtx" &&
      fields.get("description") is Some(String(description)) &&
      description.trim() == text => None
    _ => brief
  }
  let background_job_id = match (name, is_error, brief) {
    ("mbtx", false, Some(brief)) =>
      match brief.strip_prefix("mbtx → bg ") {
        Some(id) if !id.is_blank() => Some(id.to_owned())
        _ => None
      }
    _ => None
  }
  let label = if background_job_id is Some(_) {
    match locale {
      SimplifiedChinese => "mbtx 后台"
      TraditionalChinese => "mbtx 背景"
      Japanese => "mbtx バックグラウンド"
      English => "mbtx background"
      Spanish => "mbtx segundo plano"
    }
  } else if brief is Some(brief) && !brief.is_blank() {
    tool_display_label(locale~, name, brief)
  } else if wait_label is Some(label) {
    label
  } else if pending_job_wait_label(locale~, call) is Some(label) {
    label
  } else {
    tool_display_label(locale~, name, name)
  }
  let label = if name == "mbtx" && card_fields(arguments) is Some(fields) {
    match fields.get("description") {
      Some(String(description)) if !description.is_blank() =>
        "\{label} · \{description}"
      _ =>
        match fields.get("filename") {
          Some(String(filename)) if !filename.is_blank() =>
            "\{label} · \{filename[:MAX_CHIP_CHARS]}"
          _ => label
        }
    }
  } else {
    label
  }
  let error_class = (if is_error { " error" } else { "" }) +
    failure_stage_class(name, brief, is_error)
  // mbtx uses the trailing icon for status. Other tools keep their failure
  // marker; applied plans also show their compact progress meter.
  let line : Array[@html.Html] = [
    @html.span(
      class="tool-flow",
      attrs=@html.Attrs::build().aria_hidden("true"),
      @icons.icon(@icons.icon_arrow_right),
    ),
    @html.span(
      class="tool-call-text",
      tool_caption_view(name, label, background=background_job_id is Some(_)),
    ),
  ]
  if is_error && name != "mbtx" {
    line.push(
      @html.span(
        class="tool-call-failed",
        match locale {
          SimplifiedChinese => "失败"
          TraditionalChinese => "失敗"
          Japanese => "失敗"
          English => "failed"
          Spanish => "falló"
        },
      ),
    )
  }
  line.push(@plan.fold_progress(locale~, call))
  line.push(ToolStatus::from_outcome(call.outcome).view(locale~))
  let body : Array[@html.Html] = []
  if background_job_id is Some(id) {
    body.push(
      @html.div(class="tool-call-section", [
        @html.div(class="tool-call-section-label", ui(locale, JobId)),
        @html.code(id),
        @html.button(
          title=ui(locale, CopyJobId),
          type_="button",
          attrs=@html.Attrs::build().aria_label(ui(locale, CopyJobId)),
          on_click=@clipboard.copy(@clipboard.Text(id)),
          @icons.icon(@icons.icon_copy),
        ),
      ]),
    )
  }
  // A `plan` call shows the checklist it recorded rather than its JSON, in
  // every state where that checklist is what the model asked for. A pending
  // call qualifies: the card is a record of the call, and the missing Output
  // section already marks it unfinished. A rejected one does not — the
  // malformed arguments are what the reader needs, and dressing them up as a
  // checklist would report a plan that never took effect.
  if @plan.classify(call) is Some(Applied(steps) | Pending(steps)) {
    body.push(
      @html.div(class="tool-call-section", [@plan.card(locale~, steps)]),
    )
  } else if tool_arguments_tabbed_view(
      locale~,
      tool_call_tabs_key(call.call_id, sequence),
      name,
      Some(arguments),
    )
    is Some(tabs) {
    body.push(@html.div(class="tool-call-section", [tabs]))
  } else if custom_card(locale~, name, arguments) is Some((label, card)) {
    // Some tools' arguments have a shape JSON hides, such as an `edit` split
    // across two blobs whose difference is the whole point. Those get a card.
    // A payload the card cannot read falls through to the generic rendering
    // below, so nothing is ever shown as a change that is not one.
    body.push(
      @html.div(class="tool-call-section", [
        @html.div(class="tool-call-section-label", label),
        card,
      ]),
    )
  } else {
    let trimmed = arguments.trim()
    if !trimmed.is_empty() && trimmed != "{}" {
      body.push(
        @html.div(class="tool-call-section", [
          @html.div(class="tool-call-section-label", ui(locale, ArgumentsLabel)),
          json_arguments_content(arguments).body,
        ]),
      )
    }
  }
  if !call.children.is_empty() {
    let nested : Array[@html.Html] = [
      @html.div(
        class="tool-call-section-label",
        dynamic_text(locale, DProgramCalls(call.children.length().to_string())),
      ),
    ]
    for child in call.children {
      nested.push(tool_request_view(locale~, child, sequence?))
      nested.push(tool_result_view(locale~, child, sequence?))
    }
    body.push(@html.div(class="tool-call-section", nested))
  }
  if body.is_empty() {
    @html.div(
      class="transcript-summary-row tool-call-label\{error_class}",
      line,
    )
  } else {
    line.push(disclosure_icon())
    @html.details(
      class="tool-call\{error_class}",
      [
        // The full label as the row's tooltip: a brief longer than the pane
        // is ellipsized by the stylesheet, and the body holds the arguments
        // but not the brief — hover (or opening the row, which the
        // stylesheet un-clamps) is how the whole text stays reachable.
        @html.summary(
          class="transcript-summary-row tool-call-summary",
          title=label,
          line,
        ),
        ..body,
      ],
    )
  }
}

///|
/// One tool result, separate from the request that produced it as in the viz
/// HTML renderer. A completed row remains visible even when empty; a pending
/// Codex command gets a row only after it has streamed output, and its label
/// deliberately says "output" rather than claiming completion.
fn tool_result_view(
  locale~ : @i18n.Locale = English,
  call : @transcript.ToolCall,
  sequence? : Int32,
  subrun? : SubrunLink,
) -> @html.Html {
  let key = tool_call_tabs_key(call.call_id, sequence)
  // Calls without recorded arguments have no request row. Put their status
  // on the result instead, so every call has exactly one visible status.
  let status = if call.arguments is None {
    Some(ToolStatus::from_outcome(call.outcome))
  } else {
    None
  }
  let (pending, is_error, brief, output) = match call.outcome {
    Snapshot(content~) =>
      (
        false,
        false,
        Some(ui(locale, SnapshotLabel)),
        Some(@deepseek.Content([Text(content)])),
      )
    Pending(output~) =>
      (true, false, None, output.map(text => @deepseek.Content([Text(text)])))
    // An empty result still gets its row; it just has nothing to expand.
    Done(content~, is_error~, brief~) =>
      (
        false,
        is_error,
        brief,
        if content.0.all(part => part is Text(text) && text.is_blank()) {
          None
        } else {
          Some(content)
        },
      )
  }
  result_row_view(
    locale~,
    call.name,
    call.arguments,
    pending~,
    is_error~,
    brief~,
    output,
    key,
    subrun?,
    status?,
  )
}

///|
/// The result row itself: a tool result's, or a runtime notice's, which wears
/// the same compact completed-result shape. `output` is the body the row
/// expands to, when there is one.
fn result_row_view(
  locale~ : @i18n.Locale = English,
  name : String,
  arguments : String?,
  pending~ : Bool,
  is_error~ : Bool,
  brief~ : String?,
  output : @deepseek.Content?,
  key : String,
  subrun? : SubrunLink,
  status? : ToolStatus,
) -> @html.Html {
  let display_name = tool_display_label(locale~, name, name)
  let label = match (arguments, brief, pending) {
    (None, Some(brief), _) if !brief.is_blank() =>
      tool_display_label(locale~, name, brief)
    (None, _, _) => display_name
    (_, _, true) => dynamic_text(locale, DToolOutput(display_name.to_string()))
    _ if is_error => dynamic_text(locale, DToolError(display_name.to_string()))
    _ => display_name
  }
  let error_class = (if is_error { " error" } else { "" }) +
    failure_stage_class(name, brief, is_error)
  let pending_class = if pending { " pending" } else { "" }
  let line : Array[@html.Html] = [
    @html.span(
      class="tool-flow",
      attrs=@html.Attrs::build().aria_hidden("true"),
      @icons.icon(@icons.icon_arrow_left),
    ),
    @html.span(class="tool-result-text", tool_caption_view(name, label)),
  ]
  if failure_marker(locale~, name, brief, is_error, arguments) is Some(marker) {
    line.push(marker)
  }
  if status is Some(status) {
    line.push(status.view(locale~))
  }
  let body : Array[@html.Html] = []
  // A sub-run result names the child session it spawned in its brief. The
  // result owns the child report and therefore owns the way into its transcript.
  if subrun is Some(link) && brief is Some(brief) {
    for
      child in @transcript.subrun_child_sessions(
        name,
        brief,
        parent=link.parent,
      ) {
      body.push(subrun_chip(locale~, child, link.open))
    }
  }
  if output is Some(content) {
    for index, part in content.0 {
      match part {
        ImageUrl(url~) => body.push(image_content_view(locale~, url))
        File(file_id~) =>
          body.push(
            @html.div(class="tool-call-section", "Image file: \{file_id}"),
          )
        Text(text) => {
          let output = tool_output_tabs(locale~, name, text)
          if output is [tab] {
            body.push(
              @html.div(class="tool-call-section", [
                @html.div(class="tool-call-section-label", tab.label),
                tab.body,
              ]),
            )
          } else if output.length() > 1 {
            body.push(
              @html.div(class="tool-call-section", [
                tool_call_tabs(locale~, "\{key}-result-\{index}", output),
              ]),
            )
          }
        }
      }
    }
  }
  let result = if body.is_empty() {
    @html.div(
      class="transcript-summary-row tool-result-label\{error_class}\{pending_class}",
      line,
    )
  } else {
    line.push(disclosure_icon())
    @html.details(
      class="tool-result\{error_class}\{pending_class}",
      [
        @html.summary(
          class="transcript-summary-row tool-result-summary",
          title=label,
          line,
        ),
        ..body,
      ],
    )
  }
  result
}

///|

///|
/// Clamp tool arguments or output around skip markers before constructing the
/// transcript DOM. The code-unit bound handles huge single-line JSON payloads;
/// the line bound keeps logs readable. Slicing keeps cuts out of UTF-16
/// surrogate pairs. The transcript remains the only scroll area, so bounded
/// payloads grow the page instead of adding a nested scrollbar.
///
/// `line_prefix_width` preserves a fixed-width line marker on a retained tail
/// fragment when the code-unit cut lands inside a line. Diff rows use this for
/// their two-character `+ ` / `- ` / context marker; ordinary output leaves it
/// at zero.
fn truncate_output(content : String, line_prefix_width~ : Int32 = 0) -> String {
  let code_unit_head_limit = 12_000
  let code_unit_tail_limit = 8_000
  let bounded = if content.length() <=
    code_unit_head_limit + code_unit_tail_limit {
    content
  } else {
    let head = content[:code_unit_head_limit]
    let tail = content[content.length() - code_unit_tail_limit:]
    let retained_tail = restore_retained_tail_prefix(
      content, tail, line_prefix_width,
    )
    [
      head,
      "⋯ \{content.length() - head.length() - tail.length()} UTF-16 code units skipped ⋯",
      retained_tail,
    ].join("\n")
  }
  let head_limit = 60
  let tail_limit = 40
  let lines = [..bounded.split("\n")]
  if lines.length() <= head_limit + tail_limit + 1 {
    return bounded
  }
  [
    ..lines[0:head_limit],
    "⋯ \{lines.length() - head_limit - tail_limit} lines skipped ⋯",
    ..lines[lines.length() - tail_limit:],
  ].join("\n")
}

///|
/// Repeat a line's fixed-width prefix when `tail` starts partway through that
/// line. If the cut itself bisects the prefix, discard the retained suffix of
/// the old prefix before prepending the whole one, so `+ text` cannot become
/// `+  text`. `tail` is a suffix view of `content`, so its start is recovered
/// from their lengths after slicing has made the UTF-16 boundary safe.
fn restore_retained_tail_prefix(
  content : String,
  tail : StringView,
  line_prefix_width : Int32,
) -> String {
  if line_prefix_width <= 0 {
    return tail.to_owned()
  }
  let tail_start = content.length() - tail.length()
  let line_start = match content[:tail_start].rev_find("\n") {
    Some(index) => index + 1
    None => 0
  }
  if line_start == tail_start {
    return tail.to_owned()
  }
  let prefix = content[line_start:line_start + line_prefix_width]
  let prefix_end = line_start + prefix.length()
  let overlap = if tail_start < prefix_end {
    prefix_end - tail_start
  } else {
    0
  }
  "\{prefix}\{tail[overlap:]}"
}

///|
fn inline_code_nodes(content : String) -> Array[@html.Html] {
  let nodes : Array[@html.Html] = []
  let mut rest = content
  let mut in_code = false
  let mut done = false
  while !done {
    match rest.split_once("`") {
      Some((before, after)) => {
        let segment = before.to_owned()
        if !segment.is_empty() {
          if in_code {
            nodes.push(@html.code(class="inline-code", segment))
          } else {
            for child in @markdown.linkified_text_nodes(segment) {
              nodes.push(child)
            }
          }
        }
        rest = after.to_owned()
        in_code = !in_code
      }
      None => {
        if in_code {
          nodes.push(@html.text("`\{rest}"))
        } else if !rest.is_empty() {
          for child in @markdown.linkified_text_nodes(rest) {
            nodes.push(child)
          }
        }
        done = true
      }
    }
  }
  nodes
}

///|
/// Who is speaking, for anyone who cannot see the bubble that says so. The
/// alignment, the fill, and the rule between turns are all pure CSS, so
/// without this the transcript reaches a screen reader as an unattributed
/// stream of text. It is the same word the visible caption used to carry,
/// kept in the accessibility tree and out of the layout.
fn speaker_label(name : String) -> @html.Html {
  @html.span(class="visually-hidden", name)
}

///|
priv struct UserMarkdown {
  previewing : Bool
  toggle : @cmd.Cmd
}

///|
fn UserMarkdown::button(
  self : UserMarkdown,
  locale~ : @i18n.Locale,
) -> @html.Html {
  let (preview, source) = match locale {
    English => ("Preview Markdown", "Show source")
    SimplifiedChinese => ("预览 Markdown", "显示原文")
    TraditionalChinese => ("預覽 Markdown", "顯示原文")
    Japanese => ("Markdown をプレビュー", "元のテキストを表示")
    Spanish => ("Vista previa de Markdown", "Mostrar texto original")
  }
  let (label, glyph) = if self.previewing {
    (source, "codicon codicon-file-code")
  } else {
    (preview, "codicon codicon-markdown")
  }
  @ui.icon_button(
    label,
    class="message-copy",
    size=Action,
    on_click=self.toggle,
    @icons.icon(() => @html.span(class=glyph, "")),
  )
}

///|
fn user_message_body(
  locale~ : @i18n.Locale,
  text : String,
  markdown~ : Bool,
) -> @html.Html {
  if markdown {
    @html.div(
      class="msg-content markdown moonbit-viewer-markdown-content",
      @markdown.user_markdown_nodes(locale~, text),
    )
  } else {
    @html.div(class="msg-content", inline_code_nodes(text))
  }
}

///|
/// Only composer prose is eligible for Markdown. Keep structured envelopes,
/// mention chips, and their annotations in their own presentation.
fn user_text_nodes(
  locale~ : @i18n.Locale,
  content : String,
  markdown~ : Bool,
  on_jump? : (@mention_context.Target) -> @cmd.Cmd,
  changes? : @review_changes.Control,
) -> (Array[@html.Html], Bool) {
  if @message_context.parse(content) is Some(context) {
    return ([message_context_view(locale~, context)], false)
  }
  if @command_context.parse(content) is Some(shell) {
    return ([shell_command_view(locale~, shell)], false)
  }
  let content = @mention_context.strip_pdf_manual_edits(content)
  let body : Array[@html.Html] = []
  let task = match @mention_context.parse(content) {
    Some(parsed) => {
      let chips : Array[@html.Html] = []
      for mention in parsed.mentions {
        if mention is @mention_context.ReviewChanges(_) {
          continue
        }
        let glyph = @html.span(
          class="mention-glyph",
          @mention_context.glyph(mention),
        )
        let label_text = @mention_context.label(mention)
        let label = @html.span(class="mention-label", label_text)
        let target = @mention_context.target(mention)
        let comment = match mention {
          Annotation(comment~, ..) => Some(comment)
          _ => None
        }
        let chip = if target is Some(target) && on_jump is Some(jump) {
          let title = if comment is Some(text) {
            text
          } else if target.range is Some(range) {
            dynamic_text(
              locale,
              DJumpLine(
                target.file.to_string(),
                range.start_line_number.to_string(),
              ),
            )
          } else {
            dynamic_text(locale, DJumpFile(target.file.to_string()))
          }
          @html.button(
            class="mention-jump",
            type_="button",
            title~,
            on_click=jump(target),
            [glyph, label],
          )
        } else {
          @html.span(class="mention-body", title?=comment, [glyph, label])
        }
        chips.push(@html.div(class="mention-chip", [chip]))
      }
      if changes is Some(control) {
        chips.push(
          control.view(
            locale~,
            @mention_context.review_changes(parsed.mentions),
          ),
        )
      }
      body.push(@html.div(class="mention-tray", chips))
      for mention in parsed.mentions {
        if mention is OfficeSelection(_) && mention.comment() is Some(comment) {
          body.push(@html.div(class="msg-content", inline_code_nodes(comment)))
        }
      }
      parsed.task
    }
    None => content
  }
  if !task.is_empty() {
    body.push(user_message_body(locale~, task, markdown~))
  }
  (body, !task.is_blank())
}

///|
/// A `!` command the user ran from the composer: the `<user_shell_command>`
/// envelope the engine stored, rendered as the command line, how it ended
/// when that was not a clean exit, and its captured output.
fn shell_command_view(
  locale~ : @i18n.Locale,
  shell : @command_context.ShellCommand,
) -> @html.Html {
  let status = match shell.exit {
    "0" => None
    "failed" => Some(ui(locale, ShellFailed))
    "cancelled" => Some(ui(locale, ShellStopped))
    code => Some("exit \{code}")
  }
  let header : Array[@html.Html] = [
    @html.code(class="user-shell-line", "$ \{shell.command}"),
  ]
  if status is Some(label) {
    header.push(@html.span(class="user-shell-status", label))
  }
  // Captured output usually ends in a newline, which splits off as one empty
  // last line; it is not output anyone wants to see.
  let mut end = shell.output.length()
  while end > 0 && shell.output[end - 1].is_blank() {
    end -= 1
  }
  let lines = shell.output[:end]
  let body : Array[@html.Html] = [@html.div(class="user-shell-header", header)]
  if !lines.is_empty() {
    body.push(@html.pre(class="user-shell-output", lines.join("\n")))
  }
  if shell.output_limit_reached {
    body.push(@html.div(class="user-shell-note", ui(locale, ShellTruncated)))
  }
  @html.div(
    class=if status is Some(_) {
      "user-shell-command failed"
    } else {
      "user-shell-command"
    },
    body,
  )
}

///|
fn supported_image_content_url(url : String) -> Bool {
  url.has_prefix("data:image/png;base64,") ||
  url.has_prefix("data:image/jpeg;base64,") ||
  url.has_prefix("data:image/webp;base64,") ||
  url.has_prefix("data:image/gif;base64,") ||
  url.has_prefix("https://") ||
  url.has_prefix("http://")
}

///|
fn image_content_view(locale~ : @i18n.Locale, url : String) -> @html.Html {
  if supported_image_content_url(url) {
    @html.div(class="user-images", [
      @html.img(
        src=url,
        alt=ui(locale, AttachedImage),
        loading="lazy",
        class="user-image",
      ),
    ])
  } else {
    @html.nothing
  }
}

///|
fn user_message_view(
  locale~ : @i18n.Locale = English,
  content : @deepseek.Content,
  user_markdown~ : UserMarkdown,
  sent_at? : Double,
  anchor? : String,
  on_jump? : (@mention_context.Target) -> @cmd.Cmd,
  changes? : @review_changes.Control,
  edit? : @html.Html,
  editor? : @html.Html,
) -> @html.Html {
  if editor is Some(editor) {
    return @html.div(class="msg user", id?=anchor, [editor])
  }
  let context = if content.0 is [Text(text)] {
    @message_context.parse(text)
  } else {
    None
  }
  let body : Array[@html.Html] = if context is Some(_) {
    []
  } else {
    [speaker_label(ui(locale, YouLabel))]
  }
  let mut has_markdown_body = false
  for part in content.0 {
    match part {
      Text(text) => {
        let (nodes, eligible) = user_text_nodes(
          locale~,
          text,
          markdown=user_markdown.previewing,
          on_jump?,
          changes?,
        )
        body.append(nodes)
        has_markdown_body = has_markdown_body || eligible
      }
      ImageUrl(url~) => body.push(image_content_view(locale~, url))
      File(file_id~) =>
        body.push(
          @html.div(class="tool-call-section", "Image file: \{file_id}"),
        )
    }
  }
  let actions : Array[@html.Html] = []
  if sent_at is Some(ts) {
    let label = clock_label(locale~, ts)
    if !label.is_empty() {
      actions.push(
        @html.span(class="turn-time", [
          speaker_label(ui(locale, SentPrefix)),
          @html.text(label),
        ]),
      )
    }
  }
  if has_markdown_body {
    actions.push(user_markdown.button(locale~))
  }
  let text = if context is Some(Message(text~, ..)) {
    text
  } else {
    content.text()
  }
  if !text.is_empty() {
    actions.push(
      @markdown.copy_button(
        locale~,
        text,
        class="message-copy",
        title=ui(locale, CopyMessage),
        label=ui(locale, CopyUserMessage),
      ),
    )
  }
  if edit is Some(button) {
    actions.push(button)
  }
  // The overview rail and scroll watcher share this stable turn anchor.
  @html.div(
    class="msg user",
    id?=anchor,
    [
      @html.div(class="user-bubble", body),
      ..if !actions.is_empty() {
        [@html.div(class="user-message-actions", actions)]
      },
    ],
  )
}

///|
/// Format a durable event's stamp for its message: the clock alone for
/// something sent today, the date in front of it for anything older, and
/// nothing at all for the zero/absent stamps old stores wrote. Local time and
/// locale order come from the viewer's own environment.
fn clock_label(locale~ : @i18n.Locale = English, unix_ms : Double) -> String {
  guard !unix_ms.is_nan() && !unix_ms.is_inf() && unix_ms > 0.0 else {
    return ""
  }
  guard @interop.js_prop(@js.globalThis, "Date") is Some(date_constructor) else {
    return ""
  }
  let at : @js.Value = date_constructor.new([@js.Value::cast_from(unix_ms)])
  let now : @js.Value = date_constructor.new(([] : FixedArray[@js.Value]))
  let locales = @js.Value::cast_from([locale.tag()])
  let time_options = @js.Object::new()
  time_options["hour"] = "2-digit"
  time_options["minute"] = "2-digit"
  let clock : String = at.apply_with_string("toLocaleTimeString", [
    locales,
    time_options.to_value(),
  ])
  let at_date : String = at.apply_with_string(
    "toDateString",
    ([] : FixedArray[@js.Value]),
  )
  let today : String = now.apply_with_string(
    "toDateString",
    ([] : FixedArray[@js.Value]),
  )
  if at_date == today {
    return clock
  }
  let date_options = @js.Object::new()
  date_options["month"] = "numeric"
  date_options["day"] = "numeric"
  let date : String = at.apply_with_string("toLocaleDateString", [
    locales,
    date_options.to_value(),
  ])
  "\{date} \{clock}"
}

///|
/// The element carrying when a step committed, or `None` when it has no usable
/// stamp — an unstamped row, or the `0` old stores wrote for "no time
/// recorded".
///
/// A step's stamp is the one stamp of the Assistant event that produced it — a
/// matched tool result deliberately leaves its call's stamp alone — so a step
/// is an instant, not a span, and the column of instants down a turn is what
/// shows where its time went.
///
/// The visible label is time-only so the column stays narrow, which leaves one
/// thing it cannot say: which day. A turn running through midnight shows a
/// later step at an earlier clock time. The dated form rides along as the
/// title rather than in the column, since the ambiguity is rare and checking
/// it is deliberate.
fn step_stamp(locale~ : @i18n.Locale = English, ts? : Double) -> @html.Html? {
  guard ts is Some(ts) else { return None }
  let label = step_time_label(locale~, ts)
  guard !label.is_empty() else { return None }
  Some(
    @html.span(class="activity-time", title=clock_label(locale~, ts), [
      speaker_label(ui(locale, CommittedPrefix)),
      @html.text(label),
    ]),
  )
}

///|
/// A step's commit instant: local time to the second, never a date.
///
/// Deliberately not `clock_label`. That one dates a user's prompt, where the
/// day matters and the minute is precise enough; steps of one turn commit
/// seconds apart, so at `hh:mm` a whole turn would read as the same label
/// repeated. The date is the user message's job — a step is always inside the
/// turn already dated above it.
fn step_time_label(
  locale~ : @i18n.Locale = English,
  unix_ms : Double,
) -> String {
  guard !unix_ms.is_nan() && !unix_ms.is_inf() && unix_ms > 0.0 else {
    return ""
  }
  guard @interop.js_prop(@js.globalThis, "Date") is Some(date_constructor) else {
    return ""
  }
  let at : @js.Value = date_constructor.new([@js.Value::cast_from(unix_ms)])
  let options = @js.Object::new()
  options["hour"] = "2-digit"
  options["minute"] = "2-digit"
  options["second"] = "2-digit"
  at.apply_with_string("toLocaleTimeString", [
    @js.Value::cast_from([locale.tag()]),
    options.to_value(),
  ])
}

///|
/// One transcript item as its own stream child. `step_label` is the ordinal an
/// OpenSeek provider response carries ("#3"); every other source and kind
/// has none.
fn transcript_item_view(
  locale~ : @i18n.Locale = English,
  item : @transcript.TranscriptItem,
  on_open : (String) -> @cmd.Cmd,
  user_markdown~ : UserMarkdown,
  wait_labels~ : Map[Int32, String] = Map([]),
  anchor? : String,
  on_jump? : (@mention_context.Target) -> @cmd.Cmd,
  changes? : @review_changes.Control,
  assistant_name~ : String = "OpenSeek",
  step_label? : String,
  subrun? : SubrunLink,
  fork? : @html.Html,
  edit? : @html.Html,
  editor? : @html.Html,
  artifact_view? : (@workspace_file_ref.WorkspaceFileRef) -> @html.Html,
  excerpt_view? : (@workspace_file_ref.FileExcerptRef) -> @html.Html,
) -> @html.Html {
  match item.kind {
    User(content~) =>
      user_message_view(
        locale~,
        content,
        user_markdown~,
        sent_at?=item.ts,
        edit?,
        editor?,
        anchor?,
        on_jump?,
        changes?,
      )
    Assistant(reasoning~, prose~, calls~, replay=_, finished~, end_sequence=_) =>
      assistant_view(
        artifact_view?,
        excerpt_view?,
        locale~,
        on_open,
        prose?,
        reasoning?,
        calls~,
        wait_labels~,
        sequence?=item.sequence,
        ts?=item.ts,
        step_label?,
        assistant_name~,
        finished~,
        fork?,
        subrun?,
      )
    Answer(text) =>
      assistant_message_view(
        artifact_view?,
        excerpt_view?,
        locale~,
        text,
        on_open,
        assistant_name,
        is_danger=false,
        completed_at?=item.ts,
        show_actions=true,
        fork?,
      )
    Failure(text) | Stopped(text) =>
      assistant_message_view(
        artifact_view?,
        excerpt_view?,
        locale~,
        text,
        on_open,
        assistant_name,
        is_danger=true,
      )
    Notice(label~, brief~, is_error~, body~) =>
      notice_view(
        locale~,
        label,
        brief,
        is_error,
        body,
        ts?=item.ts,
        sequence?=item.sequence,
      )
    Summary(text) => summary_card_view(locale~, text, on_open)
    TurnEnd => @html.nothing
  }
}

///|
/// The agent's prose. A bubble still `streaming` is the in-flight answer
/// rendered live from the engine's deltas: the partial text is re-parsed as
/// markdown on every delta. Diagram fences render only after their closing
/// marker arrives; unclosed fences remain source in completed messages too.
fn assistant_message_view(
  locale~ : @i18n.Locale = English,
  content : String,
  on_open : (String) -> @cmd.Cmd,
  assistant_name : String,
  is_danger~ : Bool,
  completed_at? : Double,
  show_actions~ : Bool = false,
  fork? : @html.Html,
  streaming~ : Bool = false,
  artifact_view? : (@workspace_file_ref.WorkspaceFileRef) -> @html.Html,
  excerpt_view? : (@workspace_file_ref.FileExcerptRef) -> @html.Html,
) -> @html.Html {
  // Errors and abort notices are durable run status rather than assistant
  // prose. Keep their exact text and inline code readable in an unboxed status
  // row; only real assistant replies use markdown. Finished-terminal answers
  // share the ordinary assistant presentation.
  let body = if is_danger {
    @html.div(class="transcript-error-row", [
      @html.span(class="transcript-error-icon", @icons.icon(@icons.icon_close)),
      @html.div(
        class="msg-content transcript-error-message",
        inline_code_nodes(content),
      ),
    ])
  } else {
    @html.div(
      class="msg-content markdown moonbit-viewer-markdown-content",
      @markdown.markdown_nodes(
        locale~,
        content,
        open_file=on_open,
        artifact_view?=if show_actions && !streaming {
          artifact_view
        } else {
          None
        },
        defer_artifacts=!show_actions || streaming,
        excerpt_view?=if !streaming { excerpt_view } else { None },
        defer_excerpts=streaming,
      ),
    )
  }
  let children = [speaker_label(assistant_name), body]
  // Only an answer confirmed by the durable Finished terminal gets this row.
  // Tool-prefacing Assistant prose, checkpoint replays, danger notices, and
  // the separate streaming view are not turn-ending answers.
  if show_actions {
    let actions = [
      @markdown.copy_button(
        locale~,
        content,
        class="message-copy",
        title=ui(locale, CopyMarkdown),
        label=ui(locale, CopyAssistantMarkdown),
      ),
    ]
    if fork is Some(button) {
      actions.push(button)
    }
    // The durable row is committed only after its complete message becomes
    // available. Its store timestamp is therefore the completion instant; old
    // or client-local rows without a usable stamp simply omit the label.
    if completed_at is Some(ts) {
      let label = clock_label(locale~, ts)
      if !label.is_empty() {
        actions.push(
          @html.span(class="assistant-message-time", [
            speaker_label(ui(locale, CompletedPrefix)),
            @html.text(label),
          ]),
        )
      }
    }
    children.push(@html.div(class="assistant-message-actions", actions))
  }
  let class = if is_danger {
    "msg transcript-error"
  } else if streaming {
    "msg streaming"
  } else {
    "msg"
  }
  @html.div(class~, [@html.div(class="msg-body", children)])
}

///|
/// A compaction checkpoint: the turns above it were summarized into this text
/// and dropped from the context the next prompt carries. Deliberately not an
/// ItemKind the transcript loop batches into a turn's activity group — it
/// stands alone between turns, labeled for what it is, with the summary prose
/// behind the fold.
fn summary_card_view(
  locale~ : @i18n.Locale = English,
  content : String,
  on_open : (String) -> @cmd.Cmd,
) -> @html.Html {
  @html.div(class="activity-row", [
    @html.details(class="summary-card", [
      @html.summary(class="summary-card-label", [
        @html.span(class="summary-card-icon", @icons.icon(@icons.icon_fold)),
        @html.span(class="summary-card-text", ui(locale, ContextCompacted)),
        disclosure_icon(),
      ]),
      @html.div(
        class="msg-content markdown moonbit-viewer-markdown-content summary-card-body",
        @markdown.markdown_nodes(locale~, content, open_file=on_open),
      ),
    ]),
  ])
}

///|
/// The transcript section around its already rendered stream children (see
/// `stream_blocks`): the component memoizes those per block, so this view
/// only assembles them.
fn transcript_view(
  locale~ : @i18n.Locale = English,
  input : Input,
  pinned~ : Bool,
  overview~ : @transcript_overview.State,
  overview_emit~ : @cmd.Emit[@transcript_overview.Msg],
  stream~ : Map[String, @html.Html],
  on_jump_latest~ : @cmd.Cmd,
) -> @html.Html {
  let children = section_children(
    locale~,
    input,
    stream~,
    pinned~,
    on_jump_latest~,
  )
  // Nothing in the app reads the session back from the DOM: the component is
  // created per conversation. The attribute is a test hook only: a draft
  // rotation has no other visible signal (`rabbita_dom.spec.js`, "new-chat
  // project title filters and switches registered projects").
  let attrs = @action_menu.transcript_context_attrs()
  // Read the resolved src at tap time: local Markdown images are populated
  // lazily after the message has rendered. Linked images keep their link.
  let attrs = if @mobile_shell.owns(InlineSurfaces) {
    attrs.on_click(event => {
      guard event.target().to_element() is Some(target) &&
        target.closest("img") is Some(image) &&
        image.closest("a, button") is None &&
        image.get_attribute("src") is Some(src) &&
        supported_image_content_url(src) else {
        return @cmd.none
      }
      let alt = image.get_attribute("alt").unwrap_or("")
      @cmd.custom_cmd(_ => {
        ignore(
          @mobile_shell.event(InlineSurfaces, {
            "event": "openMedia",
            "src": src,
            "alt": alt,
          }),
        )
      })
    })
  } else {
    attrs
  }
  let scroller = @html.section(
    attrs=attrs
      .id("transcript")
      .class("transcript")
      // Text selected here gets the shell's floating reply.
      .data_set("context-quote", "")
      .data_set("transcript-session", input.active_session)
      .data_set("image-owner", input.image_owner().key())
      .data_set(
        "transcript-theme",
        if input.dark_mode {
          "dark"
        } else {
          "light"
        },
      ),
    children,
  )
  let rail = overview_rail(locale~, input, overview~, overview_emit~)
  @html.div(class="transcript-stage", [scroller, rail])
}

///|
/// Reuse the ordinary tool cards for live and retained background-job traces.
pub fn program_calls_view(
  locale~ : @i18n.Locale = English,
  data : Json?,
  parent : String,
  origin~ : @transcript.TraceOrigin = Live,
) -> @html.Html? {
  let calls = @transcript.program_calls(data, parent, origin~)
  guard !calls.is_empty() else { return None }
  let rows : Map[String, @html.Html] = Map([])
  for index, call in calls {
    rows[tool_run_row_key(call, index, "request")] = tool_request_view(
      locale~,
      call,
    )
    if tool_result_row_is_visible(call) {
      rows[tool_run_row_key(call, index, "result")] = tool_result_view(
        locale~,
        call,
      )
    }
  }
  Some(
    @html.details(class="job-program-calls", [
      @html.summary(
        dynamic_text(locale, DProgramCallsArray(calls.length().to_string())),
      ),
      @html.div(class="tool-call-section", rows),
    ]),
  )
}

///|
/// A saved transcript in a read-only surface, using the same message and tool
/// views as the main conversation without its edit, fork or subrun actions.
pub fn saved_items_view(
  locale : @i18n.Locale,
  items : Array[@transcript.TranscriptItem],
  on_open : (String) -> @cmd.Cmd,
  preview~ : Int32?,
  toggle~ : (Int32) -> @cmd.Cmd,
) -> @html.Html {
  @html.div(
    class="stream",
    [
      for index, item in items => {
        transcript_item_view(locale~, item, on_open, user_markdown={
          previewing: preview == Some(index),
          toggle: toggle(index),
        })
      }
    ],
  )
}
