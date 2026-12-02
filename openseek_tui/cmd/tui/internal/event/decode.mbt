// Mapping from the engine's typed protocol events to the TUI's `AgentEvent`.
// Reading lines, skipping blanks, and parsing each as JSON is `moonbitlang/jsonl`'s
// job (`@jsonl.each` in `cmd/tui`); `@protocol.parse` turns a parsed value into
// an `Event`; this module maps that into what the UI actually renders.

///|
/// Map one JSONL value from the engine into an `AgentEvent`.
///
/// `AgentEvent` is a view model, not a mirror of the wire: several engine events
/// fold into one UI concept (`agent_setup_failed`, `turn_failed` and
/// `compaction_failed` all read as `AgentError`), and most carry less than the
/// wire does (`usage` keeps only the derived total).
///
/// The match over `@protocol.Event` is exhaustive on purpose. Every event the
/// engine can report is either mapped or listed in the ignore arm below, so
/// adding one to the protocol breaks this build until someone decides which it
/// is — the reason this indirection exists at all. `None` here means "the engine
/// said something the UI has nothing to show for", never "we forgot".
pub fn decode_event(object : Json) -> AgentEvent? {
  guard @protocol.parse(object) is Some(event) else {
    // Not an event this engine emits: a blank-ish line, or one from a newer
    // engine. Dropping it keeps a mixed-version pair usable.
    return None
  }
  match event {
    AgentStep(_) => Some(AgentStep)
    ReasoningDelta(content~) => Some(ReasoningDelta(content))
    AssistantDelta(content~) => Some(AssistantDelta(content))
    ReasoningMessage(content~) => Some(ReasoningMessage(content))
    // The TUI renders a steer as text; images have no terminal form. Every
    // kind but the engine's own notice is something the user sent. Which of
    // the user's steers it was — typed text, or a `!` command's output — is
    // told by the tag the steer was sent with, not by its kind or its text.
    SteerApplied(kind="notice", content~, ..) =>
      Some(SteerApplied(Notice(content.text())))
    SteerApplied(content~, submission_id~, ..) =>
      Some(SteerApplied(Prompt(content.text(), submission_id~)))
    // Likewise for a dropped steer.
    SteerDropped(content~, submission_id~) =>
      Some(SteerDropped(content.text(), submission_id~))
    BackgroundNotice(content~) => Some(BackgroundNotice(content))
    AssistantMessage(content~) => Some(AssistantMessage(content))
    SessionError(error~) => Some(SessionError(error))
    // Only the derived total reaches the status line.
    Usage(usage~) =>
      Some(
        Usage({ total_tokens: usage.prompt_tokens + usage.completion_tokens, }),
      )
    ToolResult(tool_name~, content~, is_error~, ..) =>
      Some(ToolResult({ name: tool_name, content, is_error, }))
    // A call the engine could not decode never ran: show it as a failed result
    // so the transcript still accounts for the model's request.
    ToolCallDecodeError(tool_name~, error~, ..) =>
      Some(
        ToolResult({
          name: tool_name,
          content: "error: \{error}",
          is_error: true,
        }),
      )
    AgentFinished(answer~) => Some(AgentFinished(answer))
    AgentAborted(reason~) => Some(AgentAborted(reason))
    MaxStepsExhausted => Some(MaxStepsExhausted)
    AgentSetupFailed(error~) => Some(AgentError("agent setup failed: \{error}"))
    // A serve-mode turn that died with a non-cancellation error. Terminal for
    // the run even though the engine process lives on.
    TurnFailed(error~) => Some(AgentError("turn failed: \{error}"))
    // The engine rejected a command and keeps serving (no terminal event of its
    // own). Whether this should end a run depends on which command was rejected
    // — only the controller knows the active operation — so this stays a
    // non-terminal event the loop resolves (see `CommandRejected` handling).
    CommandError(error~) => Some(CommandRejected(error))
    // Compaction outcomes are terminal for the compaction run: success carries
    // the summary (the new context) for a preview, failure folds into the
    // general agent-error category like a failed turn.
    CompactionFinished(summary~, ..) => Some(CompactionFinished(summary))
    CompactionFailed(error~) => Some(AgentError("compaction failed: \{error}"))
    GoalUpdated(goal~) => Some(GoalUpdated(goal))
    GoalContinue(remaining~) => Some(GoalContinue(remaining))
    GoalBudgetExhausted(_) => Some(GoalBudgetExhausted)
    // A turn that ended at the context ceiling: run-terminal, not success.
    ContextYield(answer~, ..) => Some(ContextYield(answer))
    // A sub-run's lifecycle brackets. The id pairs starts with finishes on
    // the wire; the UI shows them as ordered transcript notices, so only
    // the display fields survive decoding.
    SubrunStarted(kind~, label~, ..) => Some(SubrunStarted(kind~, label~))
    SubrunFinished(status~, steps~, unaccounted~, ..) =>
      Some(SubrunFinished(status~, steps~, unaccounted~))
    // MCP lifecycle diagnostics, surfaced as notices so a typo'd config or a
    // dead server is visible in the UI instead of silently yielding no tools.
    // `servers` counts the configuration's entries, not successful contributors
    // — say so, since some may have failed or been skipped.
    StreamRetry(..) => Some(StreamRetry)
    // Background jobs, workflow runs and the MCP status snapshot have no TUI
    // surface yet; the MCP lifecycle notices below still report each server.
    JobChanged(..)
    | JobsSnapshot(..)
    | JobStopResult(..)
    | WorkflowStarted(..)
    | WorkflowFinished(..)
    | McpStatus(..) => None
    McpToolsRegistered(servers~, tools~, ..) =>
      Some(
        BackgroundNotice(
          "MCP: registered \{tools} tool(s) from \{servers} configured server(s)",
        ),
      )
    McpConnectFailed(server~, ..) =>
      Some(
        BackgroundNotice("MCP: server `\{mcp_safe(server)}` failed to connect"),
      )
    McpListToolsFailed(server~, ..) | McpListToolsTimeout(server~) =>
      Some(
        BackgroundNotice(
          "MCP: server `\{mcp_safe(server)}` did not list its tools",
        ),
      )
    McpConfigUnreadable(path~, error~) | McpConfigInvalid(path~, error~) =>
      Some(
        BackgroundNotice(
          "MCP config error (\{mcp_safe(path)}): \{mcp_safe(error)}",
        ),
      )
    // This UI cannot answer a permission question — it has no prompt for one —
    // so it says so rather than dropping the line. The engines this UI starts
    // default to `--approval never` and never ask; an engine reached through
    // `--engine` is somebody else's, and a turn of theirs will sit here
    // indefinitely, since nothing behind the question times out. Naming that is
    // the difference between a UI that looks hung and one that tells you to
    // interrupt it.
    ApprovalRequested(tool_name~, detail~, ..) =>
      Some(
        BackgroundNotice(
          "\{tool_name} is asking permission to \{detail}, which this UI cannot answer — the turn will wait indefinitely unless you interrupt it",
        ),
      )
    // Deliberately not shown. Each of these is a decision, and the compiler now
    // holds us to making one: a new protocol event lands here as a build error
    // rather than as a line the UI drops without anyone noticing.
    //
    // `compaction_started` and the auto-compaction lifecycle carry no
    // controller-visible state — the run already reads busy. The goal and plan
    // reminders, checks, and block/unblock markers are instructions to the
    // model, not news for the user; the standing goal reaches the UI as
    // `goal_updated`. `session_started` and `workspace_created` describe a
    // headless run's setup, which the TUI performs itself. The
    // remaining MCP events are per-tool registry bookkeeping, already summarized
    // by `mcp_tools_registered`. `approval_resolved` retires a prompt this UI
    // never showed — the request arm above is a one-off notice, not a live
    // card — so there is nothing here to take back. `prediction_result`
    // reports an auxiliary completion that never reaches the transcript.
    CeilingContinuePaused(reason~) =>
      Some(BackgroundNotice("Auto-continuation paused: \{reason}"))
    PredictionResult(..)
    | ApprovalResolved(..)
    | CompactionStarted(..)
    | AutoCompactionStarted(..)
    | AutoCompactionFinished(..)
    | AutoCompactionFailed(..)
    | CeilingContinue
    | GoalBlocked(..)
    | GoalUnblocked
    | GoalCheck(..)
    | GoalReminder(..)
    | PlanReminder(..)
    | SessionStarted(..)
    | WorkspaceCreated(..)
    | McpConfigIgnored(..)
    | McpToolDuplicate(..)
    | McpToolRenamed(..)
    | McpToolsCapped(..)
    | McpServerSkippedOverCap(..)
    | McpNoTools(..) => None
  }
}

///|
/// A field of an MCP diagnostic, made terminal-safe for a notice. The
/// transcript layout strips C0 but not C1, and these strings carry
/// configuration metadata, so they go through the shared sanitizer rather than
/// reaching the notice raw; 120 characters is enough for a config path.
fn mcp_safe(text : String) -> String {
  @cli.terminal_safe_line(text, limit=120)
}
