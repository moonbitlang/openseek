///|
/// A minimal call retains presentation text and image URLs, never edit
/// previews, raw parameters or text output.
#derive(Eq)
priv struct MinimalCall {
  key : String
  tool_name : String
  caption : String
  status : ToolStatus
  image_urls : Array[String]
}

///|
fn MinimalCall::from_tool(
  locale~ : @i18n.Locale = English,
  call : @transcript.ToolCall,
  wait_label? : String,
  key? : String,
) -> MinimalCall {
  let status = ToolStatus::from_outcome(call.outcome)
  let brief = match call.outcome {
    Snapshot(..) => Some(ui(locale, SnapshotLabel))
    Pending(..) => None
    Done(brief~, ..) => brief
  }
  // Codex briefs a shell call with its command line, which is an argument,
  // not a description; the tool name stands in for it here.
  let brief = if call.name != "shell" && brief is Some(text) && !text.is_blank() {
    Some(text)
  } else {
    None
  }
  // An mbtx brief usually reports only an exit code, so its human-written
  // description stays visible after completion, just as while the script is
  // running. Other tools keep their brief without parsing large arguments.
  let caption = if wait_label is Some(text) {
    text
  } else if call.name == "mbtx" && argument_description(call) is Some(text) {
    text
  } else if brief is Some(text) {
    if call.name == "job_output" {
      match locale {
        English => "Read output of \{text}"
        Spanish => "Leer la salida de \{text}"
        SimplifiedChinese => "读取输出：\{text}"
        TraditionalChinese => "讀取輸出：\{text}"
        Japanese => "出力を確認：\{text}"
      }
    } else {
      text
    }
  } else if call.name != "mbtx" && argument_description(call) is Some(text) {
    text
  } else {
    call.name
  }
  let image_urls : Array[String] = []
  if call.outcome is Done(content~, ..) {
    for part in content.0 {
      if part is ImageUrl(url~) && supported_image_content_url(url) {
        image_urls.push(url)
      }
    }
  }
  {
    key: key.unwrap_or(call.call_id),
    tool_name: call.name,
    caption,
    status,
    image_urls,
  }
}

///|
/// Tool identities stay independent of descriptions and success/failure status.
/// Use the same monochrome Codicons as app controls; status stays on the right.
fn MinimalCall::icon(self : MinimalCall) -> @html.Html {
  if tool_caption_icon(self.tool_name) is Some(icon) {
    return icon
  }
  match self.tool_name {
    "read" => @icons.icon_book()
    "write" => @icons.icon_file()
    "remove" => @icons.icon_trash()
    "shell" => @icons.icon_terminal()
    "web_search" | "webSearch" => @icons.icon_search()
    "imageView" => @icons.icon_file_media()
    "imageGeneration" => @icons.icon_image_sparkle()
    "enteredReviewMode" | "exitedReviewMode" => @icons.icon_diff_multiple()
    "submit_review" => @icons.icon_send()
    "review" | "spawn_agent" => @icons.icon_robot()
    "wait_agent" => @icons.icon_watch()
    "send_input" | "send_message" => @icons.icon_comment()
    "resume_agent" => @icons.icon_play()
    "followup_task" => @icons.icon_send()
    "interrupt_agent" => @icons.icon_debug_stop()
    "close_agent" => @icons.icon_debug_stop()
    "list_agents" => @icons.icon_organization()
    "submit_result" | "submit_answer" | "submit_pattern_repair" =>
      @icons.icon_send()
    "plan" => @icons.icon_tasklist()
    "goal" => @icons.icon_target()
    "finish" => @icons.icon_check()
    "sleep" => @icons.icon_watch()
    _ => @icons.icon_tools()
  }
}

///|
/// The `description` argument a tool call was given, when its payload is a
/// readable object carrying one. Use the same pre-parse payload ceiling as
/// detailed cards: a brief must not require parsing an arbitrarily large script.
fn argument_description(call : @transcript.ToolCall) -> String? {
  guard call.arguments is Some(arguments) else { return None }
  guard card_fields(arguments) is Some(fields) else { return None }
  if fields.get("description") is Some(String(text)) && !text.is_blank() {
    Some(text)
  } else {
    None
  }
}

///|
#derive(Eq)
priv struct MinimalPart {
  identity : String
  content : MinimalContent
}

///|
/// Background notifications share the ordered work log inside a folded tool
/// group, without increasing the pending-tool count.
#derive(Eq)
priv enum MinimalActivity {
  Call(MinimalCall)
  Notice(identity~ : String, text~ : String, error~ : Bool)
}

///|
/// Only running work needs a status in minimal mode. A failed attempt is part
/// of the process; the turn's terminal outcome owns any error presentation.
fn has_pending_activity(entries : Array[MinimalActivity]) -> Bool {
  entries.any(entry => entry is Call({ status: Pending, .. }))
}

///|
#derive(Eq)
priv enum MinimalContent {
  Prose(
    text~ : String,
    assistant~ : String,
    finished~ : Bool,
    live~ : Bool,
    // The durable commit instant of the item this prose came from, shown
    // beside the copy action on a finished answer exactly as detailed mode's
    // completion stamp is. `None` for prose still inside the process, for a
    // context-ceiling answer an older store left unstamped, and for the live
    // streaming bubble.
    completed_at~ : Double?,
    fork~ : ForkAction?,
  )
  Activity(Array[MinimalActivity], live_run~ : @transcript.RunHeartbeat?)
  Note(text~ : String, error~ : Bool)
  ContextSummary(String)
  Messages(Array[MinimalPart])
}

///|
fn MinimalContent::has_live_process(self : MinimalContent) -> Bool {
  match self {
    Activity(_, live_run=Some(_)) => true
    Messages(parts) => parts.any(part => part.content.has_live_process())
    _ => false
  }
}

///|
/// This accumulator exists only while projecting an input. None of its mutable
/// arrays is shared with application state or with a previous render.
priv struct MinimalStream {
  stream : TranscriptSectionKey
  blocks : Array[Block]
  mut sections : Array[MinimalSection]
  mut parts : Array[MinimalPart]
  // Preceding non-activity boundary within the current Messages block so each
  // folded tool group keeps a stable DOM key across updates.
  mut activity_boundary : String?
}

///|
priv enum MinimalSection {
  User(row~ : VisibleRow, anchor~ : String, edit~ : UserEditAction?)
  Process(Array[MinimalPart])
  // A context checkpoint is independently expandable, regardless of whether
  // its producer records it before or after the turn's terminal guidance.
  Checkpoint(MinimalPart)
}

///|
fn MinimalStream::flush_parts(self : MinimalStream) -> Unit {
  if !self.parts.is_empty() {
    self.sections.push(Process(self.parts))
    self.parts = []
  }
}

///|
fn MinimalStream::push_part(
  self : MinimalStream,
  identity : String,
  content : MinimalContent,
) -> Unit {
  self.parts.push({ identity, content, })
  self.activity_boundary = Some(identity)
}

///|
fn MinimalStream::push_activity(
  self : MinimalStream,
  entries : Array[MinimalActivity],
) -> Unit {
  if self.parts is [.., last] && last.content is Activity(previous, ..) {
    self.parts[self.parts.length() - 1] = {
      ..last,
      content: Activity([..previous, ..entries], live_run=None),
    }
  } else {
    let identity = match self.activity_boundary {
      Some(boundary) => "activity\u{0}\{boundary}"
      None => "activity"
    }
    self.parts.push({ identity, content: Activity(entries, live_run=None), })
  }
}

///|
fn MinimalStream::push_block(self : MinimalStream, part : MinimalPart) -> Unit {
  // User rows delimit outer message groups. Keep all assistant content,
  // including live text and the final answer, inside that group's layout.
  // These arrays belong only to this projection, never a previous render.
  if self.blocks is [.., { content: Minimal(Messages(parts)), .. }] {
    parts.push(part)
    return
  }
  self.blocks.push({
    stream: self.stream,
    // Anchor the group to its preceding user, not its first child: the
    // process before a final answer leaves the group at final, while sibling
    // checkpoints and their browser-owned expansion state must survive.
    key: if self.blocks is [.., previous] {
      { value: "minimal-messages\u{0}\{previous.key.wire()}", }
    } else {
      { value: "minimal-messages", }
    },
    content: Minimal(Messages([part])),
  })
}

///|
fn MinimalStream::push_terminal(
  self : MinimalStream,
  identity : String,
  content : MinimalContent,
) -> Unit {
  self.push_block({ identity, content, })
  self.activity_boundary = Some(identity)
}

///|
/// Only an explicit final answer retires the preceding process: minimal mode
/// shows an answered turn as its answer alone. User inputs split processes
/// without ending a turn. A stop, failure, or empty success keeps the same
/// process visible, fencing it off from the next turn.
fn MinimalStream::finish(
  locale~ : @i18n.Locale = English,
  self : MinimalStream,
  answered~ : Bool,
  live_run? : @transcript.RunHeartbeat,
) -> Unit {
  self.flush_parts()
  let last_section = self.sections.length() - 1
  for section_index, section in self.sections {
    match section {
      Checkpoint(part) => self.push_block(part)
      User(row~, anchor~, edit~) =>
        self.blocks.push({
          stream: self.stream,
          key: { value: "minimal-user\u{0}\{row.identity}", },
          content: Item(
            fork=None,
            edit~,
            item=row.item,
            anchor=Some(anchor),
            step_label=None,
            assistant_name=ui(locale, AssistantLabel),
            subrun_parent=None,
            wait_labels=Map([]),
          ),
        })
      Process(parts) =>
        if !answered {
          let last_part = parts.length() - 1
          for part_index, part in parts {
            let part = if section_index == last_section &&
              part_index == last_part &&
              live_run is Some(_) &&
              part.content is Activity(entries, ..) {
              { ..part, content: Activity(entries, live_run~), }
            } else {
              part
            }
            self.push_block(part)
          }
        }
    }
  }
  self.sections = []
}

///|
fn Input::minimal_blocks(self : Input) -> @vector.Vector[Block] {
  let locale = self.locale
  let builder : MinimalStream = {
    stream: TranscriptSectionKey::stream(self),
    blocks: [],
    sections: [],
    parts: [],
    activity_boundary: None,
  }
  let assistant = self.source.assistant_name()
  let descriptions : Map[String, String] = Map([])
  let mut previous_turn : String? = None
  for index, row in self.items {
    // A later Codex answer only retires the process in its own turn.
    if previous_turn is Some(prev) && row.turn != previous_turn {
      builder.finish(locale~, answered=false)
      builder.activity_boundary = Some("after-turn\u{0}\{prev}")
    }
    previous_turn = row.turn
    let identity = row.identity
    match row.item.kind {
      User(..) => {
        builder.flush_parts()
        builder.sections.push(
          User(
            row~,
            edit=self.user_edit_action(row.item),
            anchor=@transcript_overview.TurnKey::of(row.item, index~).anchor(),
          ),
        )
        builder.activity_boundary = None
      }
      Assistant(prose~, calls~, finished~, ..) => {
        if finished && prose is Some(text) && !text.is_blank() {
          builder.finish(locale~, answered=true)
          builder.push_terminal(
            "final\u{0}\{identity}",
            Prose(
              text~,
              assistant~,
              finished=true,
              live=false,
              completed_at=row.item.ts,
              fork=self.fork_action(row.item),
            ),
          )
        } else if prose is Some(text) && !text.is_blank() {
          builder.push_part(
            "prose\u{0}\{identity}",
            Prose(
              text~,
              assistant~,
              finished=false,
              live=row.streaming,
              completed_at=None,
              fork=None,
            ),
          )
        }
        // Reuse detailed mode's recorded job names, scoped to this transcript.
        for call in calls {
          collect_job_description(call, descriptions)
        }
        let activity : Array[MinimalActivity] = []
        for call_index, call in calls {
          activity.push(
            Call(
              MinimalCall::from_tool(
                locale~,
                call,
                wait_label?=pending_job_wait_label(locale~, call, descriptions~),
                key="\{identity}\u{0}\{call_index}\u{0}\{call.call_id}",
              ),
            ),
          )
          // Program calls are recorded under their parent. Preserve their
          // status and captions in the minimal work log as well.
          for child_index, child in call.children {
            activity.push(
              Call(
                MinimalCall::from_tool(
                  locale~,
                  child,
                  key="\{identity}\u{0}\{call_index}\u{0}child\u{0}\{child_index}\u{0}\{child.call_id}",
                ),
              ),
            )
          }
        }
        if !activity.is_empty() {
          builder.push_activity(activity)
        }
      }
      Answer(text) => {
        builder.finish(locale~, answered=!text.is_blank())
        if !text.is_blank() {
          builder.push_terminal(
            "final\u{0}\{identity}",
            Prose(
              text~,
              assistant~,
              finished=true,
              live=false,
              completed_at=row.item.ts,
              fork=self.fork_action(row.item),
            ),
          )
        } else {
          builder.activity_boundary = Some("answer\u{0}\{identity}")
        }
      }
      TurnEnd => {
        builder.finish(locale~, answered=false)
        builder.activity_boundary = Some("turn\u{0}\{identity}")
      }
      Failure(text) => {
        builder.finish(locale~, answered=false)
        builder.push_terminal(
          "failure\u{0}\{identity}",
          Note(text~, error=true),
        )
      }
      Stopped(_) => {
        builder.finish(locale~, answered=false)
        builder.push_terminal(
          "stopped\u{0}\{identity}",
          Note(text=ui(locale, ShellStopped), error=false),
        )
      }
      Notice(label~, brief~, is_error~, body~) => {
        let text = tool_display_label(
          locale~,
          label,
          brief.unwrap_or(body.unwrap_or(label)),
        )
        if label == "runtime notice" {
          builder.push_activity([Notice(identity~, text~, error=is_error)])
        } else {
          builder.push_part(
            "notice\u{0}\{identity}",
            Note(text~, error=is_error),
          )
        }
      }
      Summary(text) => {
        builder.flush_parts()
        let summary_id = "summary\u{0}\{identity}"
        builder.sections.push(
          Checkpoint({ identity: summary_id, content: ContextSummary(text), }),
        )
        builder.activity_boundary = Some(summary_id)
      }
    }
  }
  let has_streaming = self.streaming_response is Some(text) && !text.is_blank()
  if has_streaming {
    builder.finish(locale~, answered=false)
  } else {
    builder.finish(locale~, answered=false, live_run?=self.run)
  }
  if self.streaming_response is Some(text) && !text.is_blank() {
    builder.push_block({
      identity: "live\u{0}\{self.streaming_identity}",
      content: Prose(
        text~,
        assistant~,
        finished=false,
        live=true,
        completed_at=None,
        fork=None,
      ),
    })
  }
  if builder.blocks.is_empty() &&
    self.items.is_empty() &&
    self.streaming_response is None &&
    self.streaming_reasoning is None {
    builder.blocks.push({
      stream: builder.stream,
      key: TranscriptRenderKey::empty(),
      content: Empty(self.empty_content()),
    })
  }
  if self.has_draft_notices() {
    @vector.from_array(
      [
        {
          stream: builder.stream,
          key: TranscriptRenderKey::empty(),
          content: Empty(self.empty_content()),
        },
        ..builder.blocks,
      ],
    )
  } else {
    @vector.from_array(builder.blocks)
  }
}

///|
/// Summary selection for a folded activity group. Both the heading caption and
/// its icon come from the last tool call in transcript order.
fn latest_activity_call(entries : Array[MinimalActivity]) -> MinimalCall? {
  let mut latest : MinimalCall? = None
  for entry in entries {
    if entry is Call(call) {
      latest = Some(call)
    }
  }
  latest
}

///|
fn activity_summary_caption(
  locale~ : @i18n.Locale = English,
  entries : Array[MinimalActivity],
) -> String {
  match latest_activity_call(entries) {
    Some(call) => call.caption
    None => ui(locale, ViewActivity)
  }
}

///|
fn MinimalActivity::render(
  locale~ : @i18n.Locale = English,
  self : MinimalActivity,
) -> @html.Html {
  match self {
    Notice(text~, error~, ..) =>
      @html.div(
        class=if error {
          "minimal-note minimal-runtime-note transcript-error-message"
        } else {
          "minimal-note minimal-runtime-note"
        },
        title=text,
        [
          @html.span(
            class="minimal-tool-icon",
            attrs=@html.Attrs::build().role("img").aria_label("runtime notice"),
            if error {
              @icons.icon_error()
            } else {
              @icons.icon_bell()
            },
          ),
          @html.span(
            class="minimal-note-text",
            tool_caption_text("runtime notice", text),
          ),
        ],
      )
    Call(call) => {
      let heading : Array[@html.Html] = [
        @html.span(
          class="minimal-tool-icon",
          attrs=@html.Attrs::build().aria_hidden("true").title(call.tool_name),
          call.icon(),
        ),
        @html.span(
          class=if call.image_urls.is_empty() {
            "minimal-call-caption"
          } else {
            "minimal-call-caption minimal-summary-text"
          },
          title=call.caption,
          call.caption,
        ),
        if call.image_urls.is_empty() {
          @html.nothing
        } else {
          @html.span(
            class="minimal-chevron",
            attrs=@html.Attrs::build().aria_hidden("true"),
            @icons.icon(@icons.icon_chevron_down),
          )
        },
        if call.status is Pending {
          call.status.view(locale~)
        } else {
          @html.nothing
        },
      ]
      @html.div(
        class="minimal-call",
        [
          ..if call.image_urls.is_empty() {
            heading
          } else {
            [
              @html.details(class="minimal-image-call", open=true, [
                @html.summary(class="minimal-image-summary", heading),
                @html.div(
                  class="minimal-image-body",
                  call.image_urls.map(url => image_content_view(locale~, url)),
                ),
              ]),
            ]
          },
        ],
      )
    }
  }
}

///|
/// Key rows by their source identities: a completed program can insert nested
/// calls ahead of an existing image disclosure without replacing its DOM node.
fn minimal_activity_views(
  locale~ : @i18n.Locale,
  entries : Array[MinimalActivity],
) -> Map[String, @html.Html] {
  let rows : Map[String, @html.Html] = Map([])
  for entry in entries {
    let key = match entry {
      Call(call) => "call\u{0}\{call.key}"
      Notice(identity~, ..) => "notice\u{0}\{identity}"
    }
    rows[key] = entry.render(locale~)
  }
  rows
}

///|
fn MinimalContent::has_file_excerpts(self : MinimalContent) -> Bool {
  match self {
    Prose(text~, ..) => text.contains(@workspace_file_ref.ViewFenceLanguage)
    Messages(parts) => parts.any(part => part.content.has_file_excerpts())
    _ => false
  }
}

///|
fn MinimalContent::render(
  locale~ : @i18n.Locale = English,
  self : MinimalContent,
  actions : Actions,
  clock_ms~ : Double = 0.0,
  content_version~ : Int32 = 0,
  live_version~ : Int32 = 0,
  artifact_view? : (@workspace_file_ref.WorkspaceFileRef) -> @html.Html,
  excerpt_view? : (@workspace_file_ref.FileExcerptRef) -> @html.Html,
) -> @html.Html {
  match self {
    Messages(parts) => {
      // Preserve each child's identity while tool outcomes and live prose
      // update. Grouping must not recreate an already-open disclosure.
      // Memoize settled parts by `content_version` so 1s clock ticks only
      // re-render the live heartbeat summary.
      let children : Map[String, @html.Html] = Map([])
      for part in parts {
        let version = if part.content.has_live_process() {
          live_version
        } else {
          content_version
        }
        children[part.identity] = @html.memo_by(
          part,
          part => {
            part.content.render(
              locale~,
              actions,
              clock_ms~,
              content_version~,
              live_version~,
              artifact_view?,
              excerpt_view?,
            )
          },
          by=_ => version,
        )
      }
      @html.div(class="minimal-messages minimal-rows", children)
    }
    ContextSummary(text) =>
      @html.details(class="minimal-context-summary", [
        self.summary_view(locale~, clock_ms~),
        @html.div(
          class="minimal-process-body msg-content markdown moonbit-viewer-markdown-content",
          @markdown.markdown_nodes(locale~, text, open_file=path => {
            (actions.open)(path)
          }),
        ),
      ])
    Prose(text~, assistant~, finished~, live~, completed_at~, fork~) =>
      assistant_message_view(
        artifact_view?,
        excerpt_view?,
        locale~,
        text,
        path => (actions.open)(path),
        assistant,
        is_danger=false,
        completed_at?,
        show_actions=finished,
        fork?=fork.map(value => value.render(locale~, actions.fork)),
        streaming=live,
      )
    Note(text~, error~) =>
      @html.div(
        class=if error {
          "minimal-note transcript-error-message"
        } else {
          "minimal-note"
        },
        text,
      )
    Activity(entries, live_run~) =>
      @html.details(
        class=match live_run {
          Some({ stage: Retrying(..), .. }) => "minimal-tools retrying"
          _ => "minimal-tools"
        },
        [
          self.summary_view(locale~, clock_ms~),
          @html.memo_by(
            entries,
            entries => {
              @html.div(class="minimal-tools-body", [
                @html.div(
                  class="minimal-call-list",
                  attrs=@html.Attrs::build()
                    .role("region")
                    .aria_label(ui(locale, ToolDetails))
                    .tabindex(0),
                  minimal_activity_views(locale~, entries),
                ),
              ])
            },
            by=_ => content_version,
          ),
        ],
      )
  }
}

///|
/// Keep native disclosure semantics while drawing the same chevron used by
/// application controls. When an activity group owns the active run heartbeat,
/// show the animated dots and live status metadata directly in the summary row.
fn MinimalContent::summary_view(
  locale~ : @i18n.Locale = English,
  self : MinimalContent,
  clock_ms~ : Double = 0.0,
) -> @html.Html {
  let (leading, stage_sr, text, meta, status) = match self {
    ContextSummary(_) =>
      (
        @html.span(
          class="minimal-tool-icon",
          attrs=@html.Attrs::build().aria_hidden("true"),
          @icons.icon_fold(),
        ),
        @html.nothing,
        ui(locale, ContextSummary),
        None,
        @html.nothing,
      )
    Activity(entries, live_run=Some(run)) => {
      let latest = latest_activity_call(entries)
      let (text, meta) = run_status_parts(
        locale,
        run,
        clock_ms,
        working_caption?=latest.map(call => call.caption),
      )
      // When the visible summary shows the latest tool caption instead of the
      // stage label, expose the localized run stage for assistive technology.
      let stage_sr = match (run.stage, latest) {
        (Working | Thinking, Some(_)) =>
          @html.span(
            class="visually-hidden",
            "\{run_stage_label(locale, run.stage)} ",
          )
        _ => @html.nothing
      }
      (run_status_dots(run.stage), stage_sr, text, meta, @html.nothing)
    }
    Activity(entries, live_run=None) => {
      let latest = latest_activity_call(entries)
      (
        @html.span(
          class="minimal-tool-icon",
          attrs=@html.Attrs::build().aria_hidden("true"),
          match latest {
            Some(call) => call.icon()
            None => @icons.icon_comment()
          },
        ),
        @html.nothing,
        activity_summary_caption(locale~, entries),
        None,
        if has_pending_activity(entries) {
          @html.span(
            class="minimal-tool-status",
            ToolStatus::Pending.view(locale~),
          )
        } else {
          @html.nothing
        },
      )
    }
    _ =>
      (
        @html.nothing,
        @html.nothing,
        ui(locale, ViewActivity),
        None,
        @html.nothing,
      )
  }
  @html.summary(class="minimal-activity-summary", [
    leading,
    stage_sr,
    @html.span(class="minimal-summary-text", title=text, text),
    match meta {
      Some(label) => @html.span(class="minimal-summary-meta", label)
      None => @html.nothing
    },
    @html.span(
      class="minimal-chevron",
      attrs=@html.Attrs::build().aria_hidden("true"),
      @icons.icon(@icons.icon_chevron_down),
    ),
    status,
  ])
}
