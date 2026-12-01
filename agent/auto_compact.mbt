///|
/// Soft context ceiling, percent of the model window: at or past it the
/// turn ENDS at the current step's boundary — gracefully. A tool batch
/// measured in the soft band still executes (aggregate-budgeted, see
/// `soft_batch_fits`), the checkpoint covers its real results, and nothing
/// is discarded or re-issued. Crossings land in the soft band whenever one
/// round grows the context by less than the tier gap, which makes graceful
/// exits the common case. The guard is a ceiling guard, not a cost
/// optimization: rewriting the model-facing prefix busts DeepSeek
/// prefix-cache pricing, so it must fire only where the alternative is
/// request failure.
let soft_context_ceiling_percent = 70

///|
/// Hard context ceiling: at or past it no tool batch STARTS — every call
/// is skip-closed (completion salvage aside) so the checkpoint request
/// stays bounded by the measured usage plus a few bytes of notes. Only
/// reachable when a single round jumped the entire soft band, i.e. the
/// previous batch returned enormous results — exactly when more unmeasured
/// execution is dangerous. The headroom above must still fit the
/// summary-generation request, which resends the projected history plus
/// the checkpoint prompt.
let hard_context_ceiling_percent = 80

///|
/// Whether `tokens` reaches `percent` of the model's context window.
fn AgentLoop::at_context_share(
  self : Self,
  tokens : Int64,
  percent : Int32,
) -> Bool {
  tokens * 100 >= self.client.context_window().to_int64() * percent.to_int64()
}

///|
/// The turn must end at this step's boundary. `total_tokens` — last prompt
/// plus completion — is the closest available proxy for the next request's
/// prompt size; `extra_result_chars` adds the current batch's recorded
/// results (measured AFTER usage was), so a below-threshold response whose
/// batch grew the context into the soft band still ends compacted.
fn AgentLoop::at_soft_context_ceiling(
  self : Self,
  usage : @deepseek.Usage,
  extra_result_chars~ : Int64 = 0,
) -> Bool {
  self.at_context_share(
    usage.total_tokens.to_int64() + extra_result_chars,
    soft_context_ceiling_percent,
  )
}

///|
/// No tool batch may start; skip-close and yield.
fn AgentLoop::at_hard_context_ceiling(
  self : Self,
  usage : @deepseek.Usage,
) -> Bool {
  self.at_context_share(
    usage.total_tokens.to_int64(),
    hard_context_ceiling_percent,
  )
}

///|
/// Token allowance the checkpoint request needs beyond the projected
/// history: the checkpoint prompt and message wrappers on the prompt side,
/// PLUS the completion budget the summary itself is generated into — a
/// budget that lets a batch push the projection to the window edge would
/// leave the summary no room to be written and strand the session via
/// fail-open. Consumed by the running batch budget in
/// `AgentLoop::handle_tool_calls`.
let checkpoint_reserve_tokens : Int32 = 16_384

///|
/// Whether the NEXT tool call in an executing batch provably fits:
/// measured usage, plus the batch's results recorded so far (actual
/// sizes, 1 char >= 1 token for mostly-ASCII tool output), plus one
/// worst-case result for the call about to run, plus the checkpoint
/// reserve, stays under the window. Checked before EVERY call at EVERY
/// usage level — this, not a pre-execution estimate, is what makes batch
/// execution safe: a pre-execution worst case over the whole batch would
/// false-positive constantly (any 4-call batch would trip it on a 256K
/// window at any usage), while the running check uses real sizes and only
/// pessimizes one call ahead.
fn AgentLoop::next_call_fits(
  self : Self,
  usage : @deepseek.Usage,
  spent_result_chars : Int64,
) -> Bool {
  let window = self.client.context_window().to_int64()
  usage.total_tokens.to_int64() +
  spent_result_chars +
  max_tool_result_chars.to_int64() +
  checkpoint_reserve_tokens.to_int64() <
  window
}

///|
/// Append the ceiling checkpoint: still-queued steers first, then the
/// Summary covering everything before them. Shared by both pressured
/// terminal shapes — the context yield and compact-on-finish.
///
/// The steers were already drained from the runtime queue, so they must be
/// persisted BEFORE the cancellable summary request — a cancellation mid-
/// request must find them durable, not lost (serve's turn-end drain would
/// see an empty queue and report nothing). The summary is generated from
/// the pre-steer snapshot (sessions are immutable values), so their content
/// cannot be folded into the checkpoint text; they stay verbatim past it,
/// projecting right after the summary to head the next turn.
///
/// Only summary GENERATION is fail-open: on a model/endpoint error the
/// session is returned uncompacted — a guardrail must not strand the turn —
/// and the next pressured step retries. The summary APPEND stays outside
/// the catch so a durability failure propagates like every other append.
/// Cancellation bypasses the catch and unwinds. The Bool reports whether a Summary was actually
/// appended, so callers never claim a checkpoint that does not exist.

///|
fn last_usage_plus_tail_tokens(session : @agent_session.Session) -> Int64? {
  let events = session.events()
  let mut trailing_tokens : Int64 = 0
  for index in (events.length() - 1)>=..0 {
    match events[index].item() {
      Assistant(msg) =>
        match msg.usage() {
          Some(u) => return Some(u.total_tokens.to_int64() + trailing_tokens)
          None => ()
        }
      Tool(result) =>
        trailing_tokens += @agent_session.estimate_text_tokens(
          result.content().text(),
        )
      User(msg) =>
        trailing_tokens += @agent_session.estimate_text_tokens(
          msg.content().text(),
        )
      Runtime(notice) =>
        trailing_tokens += @agent_session.estimate_text_tokens(notice.content())
      _ => ()
    }
  }
  None
}

///|
/// Whether projected `session.chat_messages()` leaves at least 20% headroom
/// below `context_window` (i.e. used <= 80% of `context_window`). When `extra_prunes`
/// are supplied for fast-path evaluation, also bounds against last measured
/// provider usage minus pruned token savings so tool-schema overhead is not ignored.
fn has_continuation_headroom(
  session : @agent_session.Session,
  context_window : Int32,
  extra_prunes? : Map[Int32, @agent_session.PruneEntry],
) -> Bool {
  let messages = match extra_prunes {
    Some(prunes) => session.chat_messages_with_prunes(prunes)
    None => session.chat_messages()
  }
  let projected = @agent_session.estimate_messages_tokens(messages)
  let effective = match extra_prunes {
    Some(_) =>
      match last_usage_plus_tail_tokens(session) {
        Some(observed) => {
          let before = @agent_session.estimate_messages_tokens(
            session.chat_messages(),
          )
          let saved = if before > projected { before - projected } else { 0L }
          let adjusted = if observed > saved { observed - saved } else { 0L }
          if adjusted > projected {
            adjusted
          } else {
            projected
          }
        }
        None => projected
      }
    None => projected
  }
  effective * 100L <= context_window.to_int64() * 80L
}

///|
async fn AgentLoop::checkpoint_at_ceiling(
  self : Self,
  session : @agent_session.Session,
  steers : ArrayView[@agent_runtime.SteerInput],
  allow_fast_prune~ : Bool = true,
) -> (@agent_session.Session, Bool) {
  let covered = session
  let session = self.apply_steer_inputs(session, steers)
  if covered.last_sequence() <= 0 {
    return (session, false)
  }
  let context_window = self.client.context_window()
  let cutoff = if allow_fast_prune {
    @agent_session.compaction_cutoff_sequence(covered, context_window~).unwrap_or(
      covered.last_sequence(),
    )
  } else {
    covered.last_sequence()
  }
  // Fast-path: test in memory whether pruning oversized tool results in
  // [1 .. cutoff] already restores >= 20% headroom.
  if allow_fast_prune {
    let prunable = @agent_session.collect_prunable_entries(
      covered,
      up_to_sequence=cutoff,
      existing=covered.active_prunes(),
    )
    if !prunable.is_empty() {
      let trial_prunes : Map[Int32, @agent_session.PruneEntry] = Map([])
      for entry in prunable {
        trial_prunes[entry.sequence] = entry
      }
      if has_continuation_headroom(
          session,
          context_window,
          extra_prunes=trial_prunes,
        ) {
        let pruned = self.append(session, session.prune_item(prunable))
        return (pruned, true)
      }
    }
  }
  // Full-span Summary over [1 .. cutoff], keeping the recent tail verbatim.
  @emit.emit(AutoCompactionStarted(from_sequence=1, to_sequence=cutoff))
  let summary = @compact.generate_compaction_summary(
    client=self.summary_client,
    covered,
    up_to_sequence=cutoff,
  ) catch {
    error => {
      @emit.emit(AutoCompactionFailed(error="\{error}"))
      return (session, false)
    }
  }
  // Post-compaction verification BEFORE persisting: if keeping the tail
  // still leaves < 20% headroom, run one bounded re-compaction covering the
  // full pre-steer span [1 .. covered.last_sequence()] so steers stay intact.
  let (final_to, final_summary) = if cutoff < covered.last_sequence() &&
    !has_continuation_headroom(
      session.compact(content=summary, from_sequence=1, to_sequence=cutoff),
      context_window,
    ) {
    let retry_to = covered.last_sequence()
    let retry_summary : String? = Some(
      @compact.generate_compaction_summary(
        client=self.summary_client,
        covered,
        up_to_sequence=retry_to,
      ),
    ) catch {
      _ => None
    }
    match retry_summary {
      Some(s) => (retry_to, s)
      None => (cutoff, summary)
    }
  } else {
    (cutoff, summary)
  }
  let final_item = session.summary_item(
    content=final_summary,
    from_sequence=1,
    to_sequence=final_to,
  )
  let compacted = self.append(session, final_item)
  @emit.emit(
    AutoCompactionFinished(
      from_sequence=1,
      to_sequence=final_to,
      summary=final_summary,
    ),
  )
  (compacted, true)
}

///|
/// End the turn at the context ceiling: the checkpoint, then the yield
/// terminal, in that order, so the turn's last event stays a terminal (the
/// session invariant every consumer of the raw log relies on) and the next
/// turn — chained by a controller, an armed goal, or the user — seeds from
/// the compacted projection.
///
/// The terminal is `Finished`: a distinct terminal kind would break old
/// readers (the session decoder is strict), and continuation machinery
/// chains finished turns. The `context_yield` event is the discriminator
/// for consumers that must not read a yield as task success.
async fn AgentLoop::yield_at_context_ceiling(
  self : Self,
  session : @agent_session.Session,
  steers : ArrayView[@agent_runtime.SteerInput],
) -> @agent_session.Session {
  // A goal(met) recorded in the turn's final batch defers its durable
  // [goal cleared] tombstone to a batch-safe boundary; every yield site
  // has the batch closed, and without this flush the tombstone would be
  // lost — current_goal() would resurrect a goal the model already met,
  // and auto-continue would keep chaining toward it.
  let session = self.flush_goal_tombstone(session)
  // A met claim yielding at the ceiling still gets its owed audit: the
  // digest lands durably BEFORE the yield terminal, so the auto-continued
  // next turn inherits the verdict instead of an unaudited claim.
  let session = self.run_pending_review(session)
  let to_sequence = session.last_sequence()
  let (session, compacted) = self.checkpoint_at_ceiling(session, steers)
  // The summary request takes seconds; steers submitted while it was in
  // flight are still preservable — drain again so they persist (uncovered,
  // after the summary) instead of being boundary-dropped at TurnDone.
  // (Compact-on-finish handles its own late steers by CONTINUING the turn
  // from the compacted projection — see finish_turn.)
  let session = self.apply_steer_inputs(session, self.runtime.pending_steers())
  self.finish_context_yield(session, to_sequence, compacted~)
}

///|
/// Seal a context yield: a `ContextYield` terminal in the log and
/// `context_yield` — not `agent_finished` — on the wire, so neither a log
/// reader nor a live consumer reads a mid-task ceiling yield as task success.
async fn AgentLoop::finish_context_yield(
  self : Self,
  session : @agent_session.Session,
  to_sequence : Int32,
  compacted~ : Bool,
) -> @agent_session.Session {
  // Starts with the shared prefix, as every yield notice does — and honest
  // about whether a checkpoint actually exists (fail-open must not promise a
  // summary that was never appended).
  let answer = if compacted {
    @agent_session.ContextYieldAnswerPrefix +
    " This turn reached the model's context window and was checkpointed. " +
    "The work is not necessarily complete — continue it in a new turn, " +
    "which starts from the checkpoint summary."
  } else {
    @agent_session.ContextYieldAnswerPrefix +
    " This turn reached the model's context window; the checkpoint " +
    "attempt failed, so the turn ended uncompacted. Continue in a new " +
    "turn — its pressure retries the checkpoint."
  }
  let session = self.append(session, Terminal(ContextYield(answer)))
  // No push_finished_message: the yield status is not an assistant message
  // — the model-facing projection skips it too (the loop ends here, but the
  // buffer must never disagree with Session::chat_messages).
  @emit.emit(ContextYield(to_sequence~, answer~))
  session
}
