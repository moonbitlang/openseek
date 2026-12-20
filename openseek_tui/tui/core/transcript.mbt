// The transcript model — committed conversation items — and its projection into
// renderable `@doc.Doc` blocks.

///|
/// The terminal state of a tool call, selecting how its bullet is styled.
#derive(Eq, Debug)
pub(all) enum ToolStatus {
  Completed
  Failed
}

///|
fn ToolStatus::style(self : ToolStatus) -> @style.Style {
  match self {
    Completed => @style.ok
    Failed => @style.error
  }
}

///|
/// A tool invocation: a `title`, an optional lifecycle `status`, and zero or more
/// `details` lines shown beneath the title. Opaque — build one with
/// `ToolCall::ToolCall`.
#derive(Debug)
struct ToolCall {
  title : @doc.Text
  status : ToolStatus?
  details : Array[@doc.Text]
}

///|
/// Build a `ToolCall` from its `title`, an optional `status`, and optional
/// `details` lines (defaulting to none); the given `details` array is copied.
pub fn ToolCall::ToolCall(
  title : @doc.Text,
  status? : ToolStatus,
  details~ : Array[@doc.Text] = [],
) -> ToolCall {
  { title, status, details: details.copy(), }
}

///|
/// One committed entry in the transcript: a submitted `Input`, an agent
/// `Response`, a `ToolCall`, an out-of-band runtime `Notice` (a titled,
/// detail-bearing block like a tool call but flagged with a `↻` marker), a
/// `Thought` (the model's completed thinking for a turn, same titled block
/// under a `✻` marker), or an `Error`.
#derive(Debug)
pub(all) enum TranscriptItem {
  Input(Input)
  Response(String)
  ToolCall(ToolCall)
  Notice(ToolCall)
  Thought(ToolCall)
  Error(String)
}

///|
/// Prefix each of `lines` with a bullet/continuation marker in `style`,
/// producing one `@doc.Text` block per line.
fn bulleted_lines(
  lines : Array[@doc.Text],
  first~ : @displaytext.DisplayText,
  rest~ : @displaytext.DisplayText,
  style~ : @style.Style,
) -> Array[@doc.Text] {
  [
    for index, line in lines => {
      line.prepend_span(Span(if index == 0 { first } else { rest }, style~))
    }
  ]
}

///|
/// The longest line, in UTF-16 code units, that `highlighted_lines` colours;
/// a response with a longer line is shown as plain text.
const MaxHighlightedLineLength : Int32 = 2000

///|
/// The longest response, in UTF-16 code units, that `highlighted_lines`
/// colours; a longer response is shown as plain text.
const MaxHighlightedLength : Int32 = 65536

///|
/// The lines of `content`, coloured as `language` by the shared highlighting
/// engine. For a Markdown response, headings (in bold), links (underlined),
/// inline code and quotes take their colours, strong text is bold and
/// emphasised text italic, and a fenced code block is coloured in the language
/// its fence names. Only styles
/// are added: the text is unchanged, Markdown markers included.
///
/// The lines fall back to plain text when the engine has no tokenizer for
/// `language`, when a line is longer than `MaxHighlightedLineLength`, or when
/// the response is longer than `MaxHighlightedLength`. Some Markdown scans
/// take time quadratic in a line's length, and dense code splits into a span
/// per token that the transcript keeps and lays out again on every resize;
/// the limits keep highlighting from delaying a response or weighing on a
/// long conversation.
fn highlighted_lines(content : String, language~ : String) -> Array[@doc.Text] {
  if content.length() > MaxHighlightedLength {
    return @doc.Text::plain(content).split_lines()
  }
  let lines = @displaytext.split_lines(content)
  let views = [ for line in lines => line.view(line.start(), line.end()) ]
  guard views.iter().all(line => line.length() <= MaxHighlightedLineLength) &&
    @highlight.highlight_lines(language, views) is Some(highlighted) else {
    // The same blocks as `Text::plain(content).split_lines()`, from the lines
    // already split.
    return [
      for line in lines => {
        Text(if line.start() == line.end() { [] } else { [Span(line)] })
      }
    ]
  }
  [
    for segments in highlighted => {
      Text(
        [
          for segment in segments => {
            Span(DisplayText(segment.text), style=segment.style)
          }
        ],
      )
    }
  ]
}

///|
let bullet : @displaytext.DisplayText = DisplayText("⏺ ")

///|
let continuation : @displaytext.DisplayText = DisplayText("  ")

///|
let square : @displaytext.DisplayText = DisplayText("■ ")

///|
/// Marker for an out-of-band runtime notice (`Notice`): a `↻` so a background
/// context update reads as a refresh, distinct from a `⏺` agent/tool line.
let notice : @displaytext.DisplayText = DisplayText("↻ ")

///|
/// Marker for a completed thinking block (`Thought`): a `✻` so the model's
/// own reasoning reads as an aside, distinct from tool output and answers.
let thought : @displaytext.DisplayText = DisplayText("✻ ")

///|
/// Render a `ToolCall` as a `marker`-bulleted title followed by its detail lines,
/// each `└`/space-indented and dimmed. Shared by the `⏺` tool-call projection and
/// the `↻` runtime-notice projection so both lay details out identically.
fn tool_call_doc(
  call : ToolCall,
  marker~ : @displaytext.DisplayText,
  marker_style~ : @style.Style,
) -> @doc.Doc {
  let texts : Array[@doc.Text] = [
    call.title.prepend_span(Span(marker, style=marker_style)),
  ]
  let mut has_detail_line = false
  for detail in call.details {
    for line in detail.split_lines() {
      let detail_marker = if has_detail_line { "    " } else { "  └ " }
      texts.push(
        line.prepend_span(Span(DisplayText(detail_marker), style=@style.dim)),
      )
      has_detail_line = true
    }
  }
  Doc(texts)
}

///|
/// Project a transcript item into a renderable `@doc.Doc`: inputs use their own
/// prefixed projection, responses become `⏺`-bulleted blocks coloured as
/// Markdown (see `highlighted_lines`), tool calls
/// render a status-styled `⏺` bullet with `└`-indented detail lines, runtime
/// notices and thoughts use the same detail layout under dim `↻` and `✻`
/// markers, and errors become an error-styled `■`-bulleted block.
pub impl @doc.ToDoc for TranscriptItem with fn to_doc(self) {
  match self {
    Input(input) => input.to_doc()
    Response(content) =>
      Doc(
        bulleted_lines(
          highlighted_lines(content, language="markdown"),
          first=bullet,
          rest=continuation,
          style=@style.dim,
        ),
      )
    ToolCall(call) => {
      let bullet_style = call.status
        .map(status => status.style())
        .unwrap_or(@style.dim)
      tool_call_doc(call, marker=bullet, marker_style=bullet_style)
    }
    Notice(call) => tool_call_doc(call, marker=notice, marker_style=@style.dim)
    Thought(call) =>
      tool_call_doc(call, marker=thought, marker_style=@style.dim)
    Error(message) => {
      let error_style = @style.error
      Doc(
        bulleted_lines(
          @doc.Text([Span(DisplayText(message), style=error_style)]).split_lines(),
          first=square,
          rest=continuation,
          style=error_style,
        ),
      )
    }
  }
}

///|
pub extend TranscriptItem with @doc.ToDoc::{to_doc}
