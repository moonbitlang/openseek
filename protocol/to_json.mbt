///|
/// An optional string field as the wire carries it: the value itself, or
/// `null`.
///
/// Not the field's own `ToJson` — MoonBit encodes `Some(v)` as the one-element
/// array `[v]`, which every decoder's string lookup rejects, silently turning a
/// present field into an absent one.
fn or_null(value : String?) -> Json {
  match value {
    Some(value) => Json(value)
    None => null
  }
}

///|
/// The event as one line's worth of JSON: its `"event"` name plus its payload,
/// flat.
///
/// This is the wire shape, and the only place it is written. `emit` writes it
/// as the whole line; the desktop host forwards it for a compaction its engine
/// died before reporting. Two writers of the same event
/// must not spell it two ways — they did once, and nothing noticed until a
/// decoder was asked to be exhaustive.
///
/// Flat, not nested under a payload key, because the writer emits each event's
/// own fields as one line; `parse` reads them from the top level.
pub fn Event::to_json(self : Event) -> Json {
  match self {
    JobChanged(kind~, job~) =>
      { "event": "job_changed", "kind": kind.to_json(), "job": job.to_json() }
    PredictionResult(source_sequence~, outcome~) =>
      {
        "event": "prediction_result",
        "source_sequence": source_sequence,
        "outcome": outcome.to_json(),
      }
    JobsSnapshot(request_id~, jobs~) =>
      { "event": "jobs_snapshot", "request_id": request_id, "jobs": Json(jobs) }
    JobStopResult(request_id~, generation~, job_id~, outcome~) =>
      {
        "event": "job_stop_result",
        "request_id": request_id,
        "generation": generation,
        "job_id": job_id,
        "outcome": outcome.to_json(),
      }
    AgentSetupFailed(error~) =>
      { "event": "agent_setup_failed", "error": error }
    AgentStep(step~) => { "event": "agent_step", "step": step }
    StreamRetry(attempt~, max_attempts~, reason~) =>
      {
        "event": "stream_retry",
        "attempt": attempt,
        "max_attempts": max_attempts,
        "reason": reason,
      }
    AgentAborted(reason~) => { "event": "agent_aborted", "reason": reason }
    AgentFinished(answer~) => { "event": "agent_finished", "answer": answer }
    MaxStepsExhausted => { "event": "max_steps_exhausted" }
    TurnFailed(error~) => { "event": "turn_failed", "error": error }
    AssistantDelta(content~) =>
      { "event": "assistant_delta", "content": content }
    ReasoningDelta(content~) =>
      { "event": "reasoning_delta", "content": content }
    AssistantMessage(content~) =>
      { "event": "assistant_message", "content": content }
    ReasoningMessage(content~) =>
      { "event": "reasoning_message", "content": content }
    Usage(usage~) => { "event": "usage", "usage": ToJson::to_json(usage) }
    ToolResult(tool_call_id~, tool_name~, is_error~, content~, brief~) =>
      {
        "event": "tool_result",
        "tool_call_id": tool_call_id,
        "tool_name": tool_name,
        "is_error": is_error,
        "content": content,
        "brief": or_null(brief),
      }
    ToolCallDecodeError(tool_call_id~, tool_name~, error~) =>
      {
        "event": "tool_call_decode_error",
        "tool_call_id": tool_call_id,
        "tool_name": tool_name,
        "error": error,
      }
    QuestionSnapshot(snapshot) =>
      { "event": "question_snapshot", "snapshot": snapshot.to_json() }
    QuestionResolved(answer, input~) =>
      {
        "event": "question_resolved",
        "answer": answer.to_json(),
        "input": input.map_or(null, input => Json(input)),
      }
    QuestionAnswerRejected(id~, error~) =>
      { "event": "question_answer_rejected", "id": id, "error": error }
    ApprovalRequested(id~, tool_name~, detail~, body~)
    | ApprovalAutoGranted(id~, tool_name~, detail~, body~) =>
      {
        "event": if self is ApprovalRequested(..) {
          "approval_requested"
        } else {
          "approval_auto_granted"
        },
        "id": id,
        "tool_name": tool_name,
        "detail": detail,
        "body": or_null(body),
      }
    ApprovalResolved(id~, outcome~) =>
      { "event": "approval_resolved", "id": id, "outcome": outcome }
    SteerApplied(kind~, content~, submission_id~) => {
      let fields : Map[String, Json] = {
        "event": "steer_applied",
        "kind": kind,
        "content": content,
      }
      if submission_id is Some(id) {
        fields["submission_id"] = Json(id)
      }
      Json(fields)
    }
    SteerDropped(content~, submission_id~) => {
      let fields : Map[String, Json] = {
        "event": "steer_dropped",
        "content": content,
      }
      if submission_id is Some(id) {
        fields["submission_id"] = Json(id)
      }
      Json(fields)
    }
    BackgroundNotice(content~) =>
      { "event": "background_notice", "content": content }
    GoalUpdated(goal~) => { "event": "goal_updated", "goal": or_null(goal) }
    GoalBlocked(reason~) => { "event": "goal_blocked", "reason": reason }
    GoalUnblocked => { "event": "goal_unblocked" }
    GoalCheck(content~) => { "event": "goal_check", "content": content }
    GoalReminder(content~) => { "event": "goal_reminder", "content": content }
    GoalContinue(remaining~) =>
      { "event": "goal_continue", "remaining": remaining }
    GoalBudgetExhausted(turns~) =>
      { "event": "goal_budget_exhausted", "turns": turns }
    PlanReminder(content~) => { "event": "plan_reminder", "content": content }
    CompactionStarted(from_sequence~, to_sequence~) =>
      {
        "event": "compaction_started",
        "from_sequence": from_sequence,
        "to_sequence": to_sequence,
      }
    CompactionFinished(from_sequence~, to_sequence~, summary~) =>
      {
        "event": "compaction_finished",
        "from_sequence": from_sequence,
        "to_sequence": to_sequence,
        "summary": summary,
      }
    CompactionFailed(error~) => { "event": "compaction_failed", "error": error }
    SubrunStarted(id~, kind~, label~) =>
      { "event": "subrun_started", "id": id, "kind": kind, "label": label }
    SubrunFinished(
      id~,
      status~,
      steps~,
      prompt_tokens~,
      completion_tokens~,
      unaccounted=Some(unaccounted),
    ) =>
      {
        "event": "subrun_finished",
        "id": id,
        "status": status,
        "steps": steps,
        "prompt_tokens": prompt_tokens,
        "completion_tokens": completion_tokens,
        "unaccounted": unaccounted,
      }
    SubrunFinished(
      id~,
      status~,
      steps~,
      prompt_tokens~,
      completion_tokens~,
      unaccounted=None,
    ) =>
      {
        "event": "subrun_finished",
        "id": id,
        "status": status,
        "steps": steps,
        "prompt_tokens": prompt_tokens,
        "completion_tokens": completion_tokens,
      }
    WorkflowStarted(id~, journal~, events~, first_child~, child_count~) =>
      {
        "event": "workflow_started",
        "id": id,
        "journal": journal,
        "events": events,
        "first_child": first_child,
        "child_count": child_count,
      }
    WorkflowFinished(id~) => { "event": "workflow_finished", "id": id }
    AutoCompactionStarted(from_sequence~, to_sequence~) =>
      {
        "event": "auto_compaction_started",
        "from_sequence": from_sequence,
        "to_sequence": to_sequence,
      }
    AutoCompactionFinished(from_sequence~, to_sequence~, summary~) =>
      {
        "event": "auto_compaction_finished",
        "from_sequence": from_sequence,
        "to_sequence": to_sequence,
        "summary": summary,
      }
    AutoCompactionFailed(error~) =>
      { "event": "auto_compaction_failed", "error": error }
    ContextYield(to_sequence~, answer~) =>
      { "event": "context_yield", "to_sequence": to_sequence, "answer": answer }
    SessionStarted(session~, session_root~, workspace_root~) =>
      {
        "event": "session_started",
        "session": session,
        "session_root": session_root,
        "workspace_root": or_null(workspace_root),
      }
    SessionError(error~) => { "event": "session_error", "error": error }
    WorkspaceCreated(dir~) => { "event": "workspace_created", "dir": dir }
    CommandError(error~) => { "event": "command_error", "error": error }
    McpStatus(status~) => { "event": "mcp_status", "status": Json(status) }
    McpConfigIgnored(reason~) =>
      { "event": "mcp_config_ignored", "reason": reason }
    McpConfigUnreadable(path~, error~) =>
      { "event": "mcp_config_unreadable", "path": path, "error": error }
    McpConfigInvalid(path~, error~) =>
      { "event": "mcp_config_invalid", "path": path, "error": error }
    McpToolsRegistered(servers~, tools~, names~) =>
      {
        "event": "mcp_tools_registered",
        "servers": servers,
        "tools": tools,
        "names": Json(names),
      }
    McpToolDuplicate(server~, tool~) =>
      { "event": "mcp_tool_duplicate", "server": server, "tool": tool }
    McpToolRenamed(from~, to~) =>
      { "event": "mcp_tool_renamed", "from": from, "to": to }
    McpToolsCapped(server~, kept~) =>
      { "event": "mcp_tools_capped", "server": server, "kept": kept }
    McpServerSkippedOverCap(server~) =>
      { "event": "mcp_server_skipped_over_cap", "server": server }
    McpConnectFailed(server~, error~) =>
      { "event": "mcp_connect_failed", "server": server, "error": error }
    McpListToolsFailed(server~, error~) =>
      { "event": "mcp_list_tools_failed", "server": server, "error": error }
    McpListToolsTimeout(server~) =>
      { "event": "mcp_list_tools_timeout", "server": server }
    McpNoTools(server~) => { "event": "mcp_no_tools", "server": server }
  }
}
