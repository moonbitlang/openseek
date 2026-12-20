///|
const ToolOutputLineLimit : Int32 = 6

///|
fn detail_texts(lines : Array[String]) -> Array[@doc.Text] {
  [
    for line in lines => @doc.dim_text(line)
  ]
}

///|
fn tool_title(result : @event.ToolResultEvent) -> @doc.Text {
  let label = if result.is_error { "Tool failed" } else { "Tool" }
  @doc.Text::plain("\{label} \{result.name}")
}

///|
fn tool_item(result : @event.ToolResultEvent) -> @ui.TranscriptItem {
  ToolCall(
    ToolCall(
      tool_title(result),
      status=if result.is_error { Failed } else { Completed },
      details=[
        for line in @preview.tool_output(result.content, ToolOutputLineLimit) => {
          Text(
            [
              for segment in line => {
                Span(DisplayText(segment.text), style=segment.style)
              }
            ],
          )
        }
      ],
    ),
  )
}

///|
/// Render a turn's completed thinking as a `✻` transcript aside: a dim
/// "thought" title over the reasoning's first and last lines. The full text
/// already streamed through the activity line; the transcript keeps a
/// compact trace the user can scroll back to, so the *why* of an answer
/// survives the moment it was streamed.
fn reasoning_item(text : String) -> @ui.TranscriptItem {
  Thought(
    ToolCall(
      @doc.dim_text("thought"),
      details=detail_texts(@preview.compact_lines(text, ToolOutputLineLimit)),
    ),
  )
}

///|
/// Lines of the post-compaction context preview shown in the transcript. The
/// summary becomes the conversation's entire context, so a fuller preview than a
/// tool's clipped output earns its space.
const CompactionPreviewLineLimit : Int32 = 12

///|
/// Render a completed compaction as a `↻` notice whose detail lines preview the
/// summary that is now the conversation's context — its head and tail, with the
/// middle elided when it runs long, the same way tool output is compacted.
fn compaction_item(summary : String) -> @ui.TranscriptItem {
  Notice(
    ToolCall(
      @doc.Text::plain("context compacted"),
      details=detail_texts(
        @preview.compact_lines(summary, CompactionPreviewLineLimit),
      ),
    ),
  )
}

///|
/// Render the result of a `!` shell command the TUI ran locally: the command
/// line as the title (with a non-zero/cancelled marker), and its full captured
/// output as dimmed detail lines. The output is already character-capped by the
/// shell collector; a truncation note is appended when that cap was hit.
fn command_item(
  command : String,
  result : Result[@command_context.ShellOutput, Error],
) -> @ui.TranscriptItem {
  match result {
    Ok(result) => {
      let title = match result.exit_code {
        Some(0) => "$ \{command}"
        Some(code) => "$ \{command} (exit \{code})"
        None => "$ \{command} (cancelled)"
      }
      let lines = @preview.split_output_lines(result.text)
      if result.output_limit_reached {
        lines.push("… output truncated")
      }
      ToolCall(
        ToolCall(
          @doc.Text::plain(title),
          status=if result.exit_code is Some(0) { Completed } else { Failed },
          details=detail_texts(lines),
        ),
      )
    }
    // Spawning/reading the shell failed: render a `(failed)` card carrying the
    // command line and the diagnostic, matching both the non-zero-exit card and
    // what `command_text_item` reconstructs from the persisted `error running
    // shell:` context on resume — the live input echo no longer carries it.
    Err(error) =>
      ToolCall(
        ToolCall(
          @doc.Text::plain("$ \{command} (failed)"),
          status=Failed,
          details=detail_texts(
            @preview.compact_lines(
              "error running shell: \{error}",
              ToolOutputLineLimit,
            ),
          ),
        ),
      )
  }
}

///|
/// Render a `!` command cancelled by Ctrl-C before it produced any result: the
/// command line with a `(cancelled)` marker and no output. A command has no
/// input echo, so this card is what keeps the cancelled command line in the
/// transcript.
fn command_cancelled_item(command : String) -> @ui.TranscriptItem {
  ToolCall(
    ToolCall(@doc.Text::plain("$ \{command} (cancelled)"), status=Failed),
  )
}

///|
/// Render a resumed `<user_shell_command>` envelope as the same `⏺ $ cmd`
/// result card a live `!` command produces, or `None` if `content` is an
/// ordinary user message. The envelope's structure is parsed by
/// `@command_context.parse`; here we only turn its parts into the title,
/// status, and truncation note the transcript shows.
fn command_text_item(content : String) -> @ui.TranscriptItem? {
  guard @command_context.parse(content) is Some(parsed) else { return None }
  let exit = parsed.exit
  let output = parsed.output
  if parsed.output_limit_reached {
    output.push("… output truncated")
  }
  let title = match exit {
    "failed" => "$ \{parsed.command} (failed)"
    "cancelled" => "$ \{parsed.command} (cancelled)"
    "0" => "$ \{parsed.command}"
    code => "$ \{parsed.command} (exit \{code})"
  }
  Some(
    ToolCall(
      ToolCall(
        @doc.Text::plain(title),
        // Show every captured line, exactly as `command_item` does live — the
        // envelope stored the full output, so a resumed `!` card must not
        // tool-compact away the middle lines and lose output the live card kept.
        status=if exit == "0" { Completed } else { Failed },
        details=detail_texts(output),
      ),
    ),
  )
}
