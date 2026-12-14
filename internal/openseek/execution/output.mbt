///|
/// Run `body` with the protocol event sink open and its stdout drain running:
/// the drain owns all stdout writes, and — spawned without `no_wait` — the
/// group only completes once the sink (closed by the `defer`, on success and
/// error alike) is fully written, so the terminal event is never lost to an
/// early process exit. The sink is opened synchronously before the spawn,
/// because `spawn_bg` does not promise the drain runs before `body` starts
/// emitting. Outside this helper the sink is closed and every event is
/// dropped, which is what a command whose stdout is a report or human text
/// wants — nothing else has to remember to close it.
pub async fn with_jsonl_stdout(body : async () -> Unit) -> Unit {
  with_stdout_drain(@emit.drain_stdout, body)
}

///|
/// Like `with_jsonl_stdout`, but for a person: the answer goes to stdout and
/// the run's progress to stderr, each event rendered by one `TextRenderer`.
/// One drain task writes both streams, so on a terminal that shows both,
/// their lines keep the events' order.
pub async fn with_text_output(
  auto_continue~ : Bool,
  body : async () -> Unit,
) -> Unit {
  let renderer = TextRenderer()
  with_stdout_drain(
    () => {
      @emit.drain(event => {
        let text = renderer.render(event, auto_continue~)
        if text.progress != "" {
          @stdio.stderr.text.write(text.progress)
        }
        if text.answer != "" {
          @stdio.stdout.text.write(text.answer)
        }
      })
    },
    body,
  )
}

///|
async fn with_stdout_drain(
  drain : async () -> Unit,
  body : async () -> Unit,
) -> Unit {
  @emit.open()
  @async.with_task_group(group => {
    group.spawn_bg(drain)
    defer @emit.close()
    body()
  })
}

///|
/// What one event adds to each output stream.
priv struct Rendered {
  answer : String
  progress : String
}

///|
/// Turns the event stream into minimal text, in the spirit of the desktop's
/// minimal transcript: stdout gets only the answer, and stderr gets a quiet
/// line per tool call, failures, and how the run ended. Reasoning, step
/// numbers, token counts and bookkeeping events stay in the session log.
///
/// The answer is printed whole when the turn finishes, not streamed: until
/// then a model message may still turn out to be intermediate, and stdout
/// must hold only the answer so `run … > answer.md` captures just that.
priv struct TextRenderer {
  /// The session this run records to, for the hint that names it.
  mut session : String?
  /// The latest model message, held back in case it is the answer. If the turn
  /// goes on instead, it was intermediate and becomes a progress line.
  mut pending : String?
}

///|
fn TextRenderer::TextRenderer() -> TextRenderer {
  { session: None, pending: None, }
}

///|
/// The text `event` adds to stdout and stderr; empty when it shows nothing.
fn TextRenderer::render(
  self : TextRenderer,
  event : @protocol.Event,
  auto_continue~ : Bool,
) -> Rendered {
  let answer = StringBuilder()
  let progress = StringBuilder()
  match event {
    SessionStarted(session~, session_root~, ..) => {
      self.session = Some(session)
      line(progress, "session \{session} (\{session_root})")
    }
    WorkspaceCreated(dir~) => line(progress, "created \{dir}")
    // A message followed by another step was intermediate.
    AgentStep(_) => self.flush(progress)
    AssistantMessage(content~) => {
      self.flush(progress)
      if !content.is_blank() {
        self.pending = Some(content)
      }
    }
    // Reading, awaiting or stopping a background job is coordination, not
    // work of its own; the job's own lines below report it.
    ToolResult(
      tool_name="job_output"
      | "job_wait"
      | "job_stop",
      is_error=false,
      ..
    ) => self.flush(progress)
    ToolResult(tool_name~, is_error=true, content~, brief~, ..) => {
      self.flush(progress)
      let label = brief.unwrap_or(tool_name)
      line(
        progress,
        "tool error: \{label}: \{error_headline(content, tool_name)}",
      )
    }
    ToolResult(tool_name~, brief~, ..) => {
      self.flush(progress)
      match brief {
        // The call moved to the background; its job's own line names it.
        // (The desktop reads the job id from this same brief prefix.)
        Some(text) if text.has_prefix("mbtx → bg ") => ()
        // A brief that only repeats the tool name says nothing.
        Some(text) if text != tool_name => line(progress, "· \{text}")
        _ => ()
      }
    }
    JobChanged(kind~, job~) => {
      let label = job.description.unwrap_or(job.command)
      match (kind, job.state) {
        // A job starts while its step's tool calls run, so a held message is
        // that step's commentary and comes first. Later events are not
        // flushed: a job can end while the final answer is held.
        (Started, _) => {
          self.flush(progress)
          line(progress, "· \{label} (in the background)")
        }
        // A job can exit 0 and still fail: its cleanup found unfinished
        // calls, say. The runtime reports that as `Failed`.
        (Failed, _) =>
          line(progress, "tool error: \{label}: \{job_failure(job)}")
        (Finished, Exited(0)) => line(progress, "· \{label} (finished)")
        (Finished, Exited(code)) =>
          line(progress, "tool error: \{label}: exited \{code}")
        (Finished, Stopped(reason)) =>
          line(progress, "· \{label} (stopped: \{reason})")
        (Finished, Interrupted) => line(progress, "· \{label} (interrupted)")
        _ => ()
      }
    }
    ToolCallDecodeError(tool_name~, error~, ..) => {
      self.flush(progress)
      line(progress, "tool error: \{tool_name}: \{error}")
    }
    StreamRetry(attempt~, max_attempts~, reason~) => {
      self.flush(progress)
      line(progress, "retrying (\{attempt}/\{max_attempts}): \{reason}")
    }
    AgentFinished(answer=result) => {
      // The answer is `result` alone. A `finish`-tool answer arrives with no
      // message of its own, so a different latest message was intermediate;
      // a blank answer prints nothing rather than borrowing that message.
      if self.pending is Some(message) && message != result {
        self.flush(progress)
      }
      self.pending = None
      if !result.is_blank() {
        answer.write_string(terminal_safe_text(result.trim_end()))
        answer.write_char('\n')
      }
    }
    MaxStepsExhausted => {
      self.flush(progress)
      line(progress, "stopped: max steps exhausted", session?=self.session)
    }
    ContextYield(..) => {
      self.flush(progress)
      if auto_continue {
        line(progress, "reached the model's context window")
      } else {
        line(
          progress,
          "stopped at the model's context window",
          session?=self.session,
        )
      }
    }
    AgentAborted(reason~) => {
      self.flush(progress)
      line(progress, "aborted: \{reason}")
    }
    TurnFailed(error~) => {
      self.flush(progress)
      line(progress, "error: \{error}")
    }
    AgentSetupFailed(error~) => line(progress, "setup failed: \{error}")
    McpConnectFailed(server~, ..) =>
      line(progress, "MCP server `\{server}` failed to connect")
    McpListToolsFailed(server~, ..) | McpListToolsTimeout(server~) =>
      line(progress, "MCP server `\{server}` did not list its tools")
    McpConfigUnreadable(path~, error~) | McpConfigInvalid(path~, error~) =>
      line(progress, "MCP config error (\{path}): \{error}")
    McpConfigIgnored(reason~) => line(progress, "MCP config ignored: \{reason}")
    // Reasoning, deltas, usage, goals, compaction, subruns, jobs and the rest
    // are in the session log.
    _ => ()
  }
  { answer: answer.to_string(), progress: progress.to_string(), }
}

///|
/// Write the pending message as a progress line: the turn went on, so it was
/// not the answer.
fn TextRenderer::flush(self : TextRenderer, progress : StringBuilder) -> Unit {
  if self.pending is Some(message) {
    line(progress, message)
  }
  self.pending = None
}

///|
/// Bound the diagnostic separately so a long reason cannot hide the
/// session needed to pick the run back up.
pub fn diagnostic_line(reason : String, session? : String) -> String {
  let reason = @cli.terminal_safe_line(reason, limit=200)
  match session {
    Some(id) => {
      let id = @cli.terminal_safe_line(id, limit=id.length())
      "\{reason} · continue with --session \{id}"
    }
    None => reason
  }
}

///|
/// A one-line status: untrusted text collapsed to a terminal-safe line.
fn line(out : StringBuilder, text : String, session? : String) -> Unit {
  out.write_string(diagnostic_line(text, session?))
  out.write_char('\n')
}

///|
/// Why a background job failed: the first error its record carries, else
/// how it ended.
fn job_failure(job : @protocol.JobRecord) -> String {
  match (job.cleanup_error, job.output_error, job.persistence_error) {
    (Some(error), _, _) | (_, Some(error), _) | (_, _, Some(error)) =>
      first_line(error)
    _ =>
      match job.state {
        Exited(code) => "exited \{code}"
        Stopped(reason) => "stopped: \{reason}"
        Interrupted => "interrupted"
        Running | Stopping => "failed"
      }
  }
}

///|
/// A tool error's reason in a few words: the first line of its output,
/// without the `[tool: … — explanation]` wrapper some tools put around it.
/// `[mbtx: BUILD failed (exit 1) — the program never ran; …]` becomes
/// `BUILD failed (exit 1)`.
fn error_headline(content : String, tool_name : String) -> String {
  let headline = first_line(content)
  let headline = match headline.strip_prefix("[") {
    Some(inner) =>
      match inner.strip_suffix("]") {
        Some(inner) => inner.to_owned()
        None => headline
      }
    None => headline
  }
  let headline = match headline.strip_prefix("\{tool_name}: ") {
    Some(rest) => rest.to_owned()
    None => headline
  }
  match headline.split(" — ").next() {
    Some(reason) if !reason.is_blank() => reason.to_owned()
    _ => headline
  }
}

///|
/// The first non-blank line of a tool's output: its headline (`mbtx` leads
/// with what failed and where), where the whole output collapsed onto one
/// line reads as noise.
fn first_line(text : String) -> String {
  for line in text.split("\n") {
    let line = line.trim()
    if line != "" {
      return line.to_owned()
    }
  }
  ""
}

///|
/// Model text as the terminal should receive it: newlines and tabs kept, every
/// other C0/C1 control and DEL dropped, so an ESC in the model's output
/// renders as nothing rather than as a terminal command.
fn terminal_safe_text(text : StringView) -> String {
  guard text.iter().any(ch => is_terminal_control(ch)) else {
    return text.to_owned()
  }
  String::from_iter(text.iter().filter(ch => !is_terminal_control(ch)))
}

///|
fn is_terminal_control(ch : Char) -> Bool {
  ch.is_control() && !(ch is ('\n' | '\t'))
}
