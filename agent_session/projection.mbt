///|
fn summary_model_content(summary : SessionSummary) -> String {
  (
    $|[conversation summary]
    $|source_events=\{summary.from_sequence()}..\{summary.to_sequence()}
    $|\{summary.content()}
  )
}

///|
/// A status line for a non-finished turn: the bare `label` when `reason` is
/// blank, otherwise the label followed by the reason on its own line.
fn agent_status_message(label : String, reason : String) -> String? {
  if reason.is_blank() {
    Some(label)
  } else {
    Some("\{label}\n\{reason}")
  }
}

///|
fn terminal_model_message(terminal : TurnTerminal) -> String? {
  match terminal {
    Finished(answer) => if answer.is_blank() { None } else { Some(answer) }
    // A context-yield terminal is synthetic run status, not something the
    // assistant said: replaying it would make the model read its own
    // ceiling notice as a prior answer — and, worse, as the "reply" to a
    // steer preserved past the checkpoint, so the steer looks handled.
    // The resumed turn starts from the checkpoint summary and any
    // preserved user input alone. (Raw-log consumers still see the
    // terminal; only the model-facing projection skips it.)
    ContextYield(_) => None
    Aborted(reason) => agent_status_message("[agent aborted]", reason)
    Interrupted(reason) => agent_status_message("[agent interrupted]", reason)
    MaxStepsExhausted =>
      agent_status_message("[agent failed]", MaxStepsExhaustedMessage)
    Failed(reason) => agent_status_message("[agent failed]", reason)
  }
}

///|
fn append_item_message(
  item : SessionItem,
  messages : Array[@deepseek.ChatMessage],
) -> Unit {
  match item {
    User(message) =>
      messages.push(
        ChatMessage(User, content=to_deepseek_parts(message.content())),
      )
    Runtime(notice) =>
      messages.push(ChatMessage(User, content=[Text(notice.content())]))
    Summary(summary) =>
      messages.push(
        ChatMessage(User, content=[Text(summary_model_content(summary))]),
      )
    Prune(_) => ()
    Assistant(message) =>
      messages.push(
        ChatMessage(
          Assistant,
          content=[Text(message.content())],
          tool_calls=message.tool_calls(),
          reasoning_content?=message.reasoning_content(),
        ),
      )
    Tool(result) =>
      messages.push(
        ChatMessage(
          Tool(result.tool_call_id()),
          content=to_deepseek_parts(result.content()),
        ),
      )
    Terminal(terminal) =>
      if terminal_model_message(terminal) is Some(content) {
        // Current final answers are stored as a full Assistant payload before
        // their terminal. The terminal seals the turn but must not replay the
        // same answer a second time.
        if !(messages.last() is Some(last) &&
          last.role is Assistant &&
          last.content.is_text_only() &&
          last.content.text() == content) {
          messages.push(ChatMessage(Assistant, content=[Text(content)]))
        }
      }
  }
}

///|
fn flush_pending_tool_calls(
  pending : Array[@deepseek.ToolCall],
  messages : Array[@deepseek.ChatMessage],
) -> Unit {
  for call in pending {
    messages.push(
      ChatMessage(Tool(call.id), content=[
        Text(
          "error: previous agent process exited before recording a result for tool \{call.name}",
        ),
      ]),
    )
  }
  pending.clear()
}

///|
fn summary_covers_event(summary_event : SessionEvent, sequence : Int32) -> Bool {
  guard summary_event.item() is Summary(summary) else { return false }
  summary_event.sequence() > sequence &&
  summary.from_sequence() <= sequence &&
  sequence <= summary.to_sequence()
}

///|
fn is_covered_by_later_summary(
  event : SessionEvent,
  events : @vector.Vector[SessionEvent],
  up_to_sequence? : Int32,
) -> Bool {
  events
  .iter()
  .any(candidate => {
    !(up_to_sequence is Some(limit) && candidate.sequence() > limit) &&
    summary_covers_event(candidate, event.sequence())
  })
}

///|
fn truncate_anchor_text(text : String, max_chars : Int32) -> String {
  if text.char_length() <= max_chars {
    text
  } else {
    let head = String::from_iter(text.iter().take(max_chars))
    "\{head}..."
  }
}

///|
fn is_sequence_covered(
  seq : Int32,
  events : @vector.Vector[SessionEvent],
  up_to_sequence? : Int32,
) -> Bool {
  events
  .iter()
  .any(candidate => {
    !(up_to_sequence is Some(limit) && candidate.sequence() > limit) &&
    summary_covers_event(candidate, seq)
  })
}

///|
fn latest_covered_plan(
  events : @vector.Vector[SessionEvent],
  up_to_sequence? : Int32,
) -> String? {
  let failed_calls : Map[String, Unit] = Map([])
  for index in (events.length() - 1)>=..0 {
    let event = events[index]
    if up_to_sequence is Some(limit) && event.sequence() > limit {
      continue
    }
    match event.item() {
      Tool(result) if result.is_error() =>
        failed_calls[result.tool_call_id()] = ()
      Assistant(message) =>
        for call in message.tool_calls() {
          if call.name == "plan" && !failed_calls.contains(call.id) {
            if !is_sequence_covered(event.sequence(), events, up_to_sequence?) {
              return None
            }
            let parsed = @json.parse(call.arguments) catch { _ => Json::null() }
            if parsed is { "steps": Array(steps), .. } && !steps.is_empty() {
              return Some(
                truncate_anchor_text(Json::array(steps).stringify(), 1_500),
              )
            }
            return None
          }
        }
      _ => ()
    }
  }
  None
}

///|
fn goal_anchor_message(session : Session, up_to_sequence? : Int32) -> String? {
  let events = session.events()
  let has_summary = events
    .iter()
    .any(event => {
      !(up_to_sequence is Some(limit) && event.sequence() > limit) &&
      event.item() is Summary(_) &&
      !is_covered_by_later_summary(event, events, up_to_sequence?)
    })
  if !has_summary {
    return None
  }
  let lines : Array[String] = []
  if session.current_goal() is Some(goal) {
    // Check if the goal marker itself is covered by a summary (not in tail).
    let mut goal_covered = false
    for index in (events.length() - 1)>=..0 {
      let event = events[index]
      if up_to_sequence is Some(limit) && event.sequence() > limit {
        continue
      }
      if event.item() is Runtime(notice) &&
        goal_marker(notice.content()) is Some(GoalSet(_)) {
        goal_covered = is_sequence_covered(
          event.sequence(),
          events,
          up_to_sequence?,
        )
        break
      }
    }
    if goal_covered {
      let status = if goal.blocked() { "blocked" } else { "active" }
      lines.push(
        "Standing goal (\{status}): \{truncate_anchor_text(goal.text(), 1_000)}",
      )
    }
  }
  if latest_covered_plan(events, up_to_sequence?) is Some(plan_json) {
    lines.push("Latest plan: \{plan_json}")
  }
  if lines.is_empty() {
    None
  } else {
    Some("[goal anchor]\n" + lines.join("\n"))
  }
}

///|
/// Whether `chat_messages()` injects a synthetic `[goal anchor]` user message
/// immediately after the system prompt for this session.
pub fn Session::has_goal_anchor(self : Session) -> Bool {
  goal_anchor_message(self) is Some(_)
}

///|
/// Collect active (non-summary-covered) pruning entries from the session log.
pub fn Session::active_prunes(self : Session) -> Map[Int32, PruneEntry] {
  let events = self.events()
  let prunes : Map[Int32, PruneEntry] = Map([])
  for event in events {
    if is_covered_by_later_summary(event, events) {
      continue
    }
    if event.item() is Prune(prune) {
      for entry in prune.entries {
        prunes[entry.sequence] = entry
      }
    }
  }
  prunes
}

///|
fn prune_tool_result_item(
  result : ToolResult,
  entry : PruneEntry,
) -> ToolResult {
  let parts = result.content().0.map(part => {
    match part {
      Text(text) =>
        @protocol.ContentPart::Text(
          prune_tool_result_text(
            text,
            head_chars=entry.head_chars,
            tail_chars=entry.tail_chars,
            source?=entry.source,
          ),
        )
      Image(_) => part
    }
  })
  ToolResult(
    tool_call_id=result.tool_call_id(),
    tool_name=result.tool_name(),
    content=parts,
    is_error=result.is_error(),
    brief?=result.brief(),
    data?=result.data(),
  )
}

///|
/// Project the durable session log into DeepSeek messages, applying `extra_prunes`
/// in memory and optionally stopping at `up_to_sequence`.
pub fn Session::chat_messages_with_prunes(
  self : Session,
  extra_prunes : Map[Int32, PruneEntry],
  up_to_sequence? : Int32,
) -> Array[@deepseek.ChatMessage] {
  let messages : Array[@deepseek.ChatMessage] = [
    ChatMessage(System, content=[Text(self.system_prompt())]),
  ]
  if goal_anchor_message(self, up_to_sequence?) is Some(anchor) {
    messages.push(ChatMessage(User, content=[Text(anchor)]))
  }
  let prunes : Map[Int32, PruneEntry] = Map([])
  let events = self.events()
  for event in events {
    if up_to_sequence is Some(limit) && event.sequence() > limit {
      break
    }
    if is_covered_by_later_summary(event, events, up_to_sequence?) {
      continue
    }
    if event.item() is Prune(prune) {
      for entry in prune.entries {
        prunes[entry.sequence] = entry
      }
    }
  }
  for seq, entry in extra_prunes {
    prunes[seq] = entry
  }
  let pending_tool_calls : Array[@deepseek.ToolCall] = []
  for event in events {
    if up_to_sequence is Some(limit) && event.sequence() > limit {
      break
    }
    // A surviving summary stands in for the events it covers, so its text is
    // emitted where the covered range starts — not where the summary event
    // was appended, which can be after uncovered later events (a stage-one
    // auto-compaction lands after the active turn's task and must not read
    // as newer input than that task).
    for candidate in events {
      if up_to_sequence is Some(limit) && candidate.sequence() > limit {
        continue
      }
      if candidate.item() is Summary(summary) &&
        summary.from_sequence() == event.sequence() &&
        !is_covered_by_later_summary(candidate, events, up_to_sequence?) {
        flush_pending_tool_calls(pending_tool_calls, messages)
        append_item_message(candidate.item(), messages)
      }
    }
    if is_covered_by_later_summary(event, events, up_to_sequence?) {
      continue
    }
    match event.item() {
      // Already emitted at the start of its covered range.
      Summary(_) | Prune(_) => ()
      Assistant(message) => {
        flush_pending_tool_calls(pending_tool_calls, messages)
        append_item_message(Assistant(message), messages)
        pending_tool_calls.append(message.tool_calls())
      }
      Tool(result) =>
        if pending_tool_calls.search_by(call => call.id == result.tool_call_id())
          is Some(index) {
          ignore(pending_tool_calls.remove(index))
          let projected = match prunes.get(event.sequence()) {
            Some(entry) => prune_tool_result_item(result, entry)
            None => result
          }
          append_item_message(Tool(projected), messages)
        }
      item => {
        flush_pending_tool_calls(pending_tool_calls, messages)
        append_item_message(item, messages)
      }
    }
  }
  flush_pending_tool_calls(pending_tool_calls, messages)
  messages
}

///|
/// Project the durable session log into DeepSeek messages with inline image data URLs.
/// ...
pub fn Session::chat_messages(self : Session) -> Array[@deepseek.ChatMessage] {
  self.chat_messages_with_prunes(Map([]))
}

///|
/// Estimate total token count of projected chat messages for context-window
/// headroom checks.
pub fn estimate_messages_tokens(
  messages : Array[@deepseek.ChatMessage],
) -> Int64 {
  let mut total : Int64 = 0
  for msg in messages {
    total += estimate_text_tokens(msg.content.text()) + 6L
    for call in msg.tool_calls {
      total += estimate_text_tokens(call.name) +
        estimate_text_tokens(call.arguments) +
        8L
    }
  }
  total
}

///|
/// Compute the compaction cutoff sequence that retains the newest
/// `tail_share_percent` (~15-20%) of `context_window` tokens verbatim, aligned on
/// balanced `tool_call`/`tool_result` pairs. Returns `None` when no older
/// span before the tail can be split off cleanly.
pub fn compaction_cutoff_sequence(
  session : Session,
  context_window~ : Int32,
  tail_share_percent~ : Int32 = 18,
) -> Int32? {
  let tail_budget = context_window.to_int64() *
    tail_share_percent.to_int64() /
    100L
  if tail_budget <= 0L {
    return None
  }
  let events = session.events()
  let needed_calls : Map[String, Unit] = Map([])
  let mut accumulated : Int64 = 0
  for index in (events.length() - 1)>=..0 {
    let event = events[index]
    if is_covered_by_later_summary(event, events) {
      continue
    }
    match event.item() {
      Tool(result) => {
        needed_calls[result.tool_call_id()] = ()
        accumulated += content_token_estimate(result.content())
      }
      Assistant(message) => {
        for call in message.tool_calls() {
          needed_calls.remove(call.id)
          accumulated += estimate_text_tokens(call.name) +
            estimate_text_tokens(call.arguments)
        }
        accumulated += estimate_text_tokens(message.content())
      }
      User(message) => accumulated += content_token_estimate(message.content())
      Runtime(notice) => accumulated += estimate_text_tokens(notice.content())
      // Never split behind a surviving Summary: doing so would exclude it from
      // [1 .. cutoff] and force re-expanding already-summarized raw events.
      Summary(_) => return None
      Prune(_) | Terminal(_) => ()
    }
    if needed_calls.is_empty() &&
      accumulated >= tail_budget &&
      !(event.item() is Tool(_)) {
      let cutoff = event.sequence() - 1
      if cutoff >= 1 {
        return Some(cutoff)
      }
      return None
    }
  }
  None
}
