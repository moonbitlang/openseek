///|
/// Model-only runtime notices stay out of the transcript on replay, matching
/// the live event path.
/// Local prefix check: this js-only package cannot depend on
/// `agent_session`'s constants.
fn is_model_directed_notice(content : String) -> Bool {
  content.has_prefix("[goal") ||
  content.has_prefix("[plan reminder]") ||
  content.has_prefix("[context checkpoint]") ||
  content.has_prefix("[Workspace PDF edits]")
}

///|
/// The notice `openseek sessions fork` writes after a fork's copied history.
/// Its text is for the model; the reader gets a marker where the fork's own
/// part of the conversation begins.
fn is_fork_notice(content : String) -> Bool {
  content.has_prefix("[session forked]")
}
