// The display-ready forms of what the engine reports: transcript entries,
// sidebar session entries, and runtime notices. The decoders in this
// package produce them from the host's wire data; the app's update and view
// construct and consume them freely, so the types are fully public.

///|
/// What one transcript item is, text included. An item is one durable session
/// event (or one client-local bubble) kept in the shape the event had: a
/// provider response stays one `Assistant` item carrying its reasoning and
/// tool calls, so the view never has to reassemble a model step from adjacent
/// rows. Each kind carries only the text it can have, so a part that may be
/// absent (a response's prose, a notice's body) is an option, never an empty
/// string.
#derive(Eq)
pub(all) enum ItemKind {
  // Preserve the ordered text and image parts through to rendering.
  User(content~ : @deepseek.Content)
  // One provider response. `reasoning` is the thinking that preceded the
  // prose, `prose` what the model said (absent for a tool-only response), and
  // `calls` the tool calls that followed it, in the model's own order.
  // `replay` marks a checkpoint copy of an answer an earlier response already
  // owns: it renders as prose but never counts as a model step. `finished`
  // marks the answer a durable Finished terminal confirmed as the turn's
  // final one, which is what earns it the copy action and completion stamp.
  Assistant(
    reasoning~ : String?,
    prose~ : String?,
    calls~ : Array[ToolCall],
    replay~ : Bool,
    finished~ : Bool,
    // The confirming Terminal event; the Assistant keeps its own identity.
    // Codex and legacy rows have no OpenSeek terminal sequence.
    end_sequence~ : Int32?,
  )
  // A turn's final answer carried by a Finished terminal whose text is not
  // the preceding response's prose: a completion-tool answer, or the
  // context-ceiling guidance.
  Answer(String)
  // A successful terminal with no final text still closes a turn. Keep this
  // boundary so a later answer cannot fold an earlier unfinished-looking run.
  TurnEnd
  // A turn that ended without an answer — an abort/cancel/failure terminal —
  // or a notice the frontend raised itself. It wears the assistant's bubble
  // but renders as plain red text, never markdown: an error's own `*` and
  // `#` are not formatting.
  Failure(String)
  // A user-interrupted turn. Detailed mode retains the failure-row appearance;
  // minimal mode presents the stop without implying a task error.
  Stopped(String)
  // A durable runtime notice with a display presence: a goal marker, or an
  // engine notice injected between turns. `label` names the family (`goal`,
  // `runtime notice`), `brief` is the one-line caption a notice folds to,
  // `is_error` marks a blocked goal, and `body` is what a multi-line notice
  // expands to.
  Notice(label~ : String, brief~ : String?, is_error~ : Bool, body~ : String?)
  // A compaction checkpoint: the turns before it were summarized into this
  // text and dropped from the context. Its own kind so the view renders it
  // as a standalone card between turns.
  Summary(String)
}

///|
/// One tool call of a provider response, in its original order. `call_id`
/// pairs the later durable result into this same call; `arguments` is what
/// the model sent (a Codex file change can carry none).
#derive(Eq)
pub(all) struct ToolCall {
  call_id : String
  name : String
  arguments : String?
  outcome : ToolOutcome
  /// Programmatic calls recorded beneath this model-issued call.
  children : Array[ToolCall]
}

///|
/// One displayable part of a tool call's outcome. Inline images carry a ready
/// URL (`data:` or `http(s)://`); deferred images carry their durable record
/// coordinates so the transcript component fetches base64 bytes only when the
/// user reveals the card or scrolls it into view.
#derive(Eq)
pub(all) enum ToolContentPart {
  Text(String)
  File(file_id~ : String)
  ImageUrl(url~ : String)
  DeferredImage(
    sequence~ : Int32,
    part_index~ : Int32,
    media_type~ : String,
    byte_length~ : Int32,
  )
}

///|
#derive(Eq)
pub(all) struct ToolContent(Array[ToolContentPart])

///|
pub fn ToolContent::text(self : ToolContent) -> String {
  self.0
  .iter()
  .filter_map(part => {
    match part {
      Text(text) => Some(text)
      File(..) | ImageUrl(..) | DeferredImage(..) => None
    }
  })
  .join("")
}

///|
/// Where a tool call stands. A call is `Pending` until its durable result
/// lands or its turn terminates abnormally; a Codex command can stream `output`
/// while still pending. `Done` carries the recorded result (possibly empty),
/// or the terminal failure when no result arrived, with an error flag and
/// optional display brief.
#derive(Eq)
pub(all) enum ToolOutcome {
  // Historical observation of a background call, with no terminal outcome yet.
  Snapshot(content~ : String)
  Pending(output~ : String?)
  Done(content~ : ToolContent, is_error~ : Bool, brief~ : String?)
}

///|
#derive(Eq)
pub(all) struct TranscriptItem {
  kind : ItemKind
  // When the durable event that produced this item was committed (unix
  // milliseconds, as the store stamps it). `None` for a client-local bubble
  // that never became a durable event, and for records written before the
  // store stamped them — the view simply shows no time for those.
  ts : Double?
  // The durable event sequence this item came from, `None` for a client-local
  // item. One event projects to at most one item, so the sequence is the
  // item's stable identity.
  sequence : Int32?
}

///|
/// The item's own text, when it has one: a user prompt, a response's prose,
/// an answer, a failure, a notice body, or a summary. A response that only
/// thought or only called tools has none.
pub fn TranscriptItem::text(self : TranscriptItem) -> String? {
  match self.kind {
    User(content~) => Some(content.text())
    Answer(text) | Failure(text) | Stopped(text) | Summary(text) => Some(text)
    Assistant(prose~, ..) => prose
    Notice(body~, ..) => body
    TurnEnd => None
  }
}

///|
/// One sidebar entry from the engine's durable session list: the session id
/// and its display title (first user message, already truncated engine-side;
/// blank or absent for a session with no user message yet). `workspace` is
/// the project resource whose store holds the session and `workspace_name`
/// its display label, both from the host's grouping. Every durable record
/// lives in a workspace store, so the resource is not optional; its
/// authority retains the device that owns the path.
#derive(Eq)
pub(all) struct SessionListItem {
  id : String
  title : String?
  workspace : @common.Uri
  workspace_name : String
  // Engine last-activity stamp (session file mtime, milliseconds). `None`
  // for a damaged directory the engine could not stat; such rows keep their
  // listing but sort after stamped ones, same as the engine's own ordering.
  updated_at_ms : Double?
  // The model the session last ran on (its `model.json`); `None` when it has
  // not recorded one.
  model_settings : @desktop_protocol.SessionModelSettings?
  // Attached pull request URLs from `artifacts.json`, in insertion order.
  pull_requests : Array[String]
}

///|
pub extend ItemKind with Eq::{equal, not_equal}

///|
pub extend ToolCall with Eq::{equal, not_equal}

///|
pub extend ToolOutcome with Eq::{equal, not_equal}

///|
pub extend SessionListItem with Eq::{equal, not_equal}

///|
pub extend TranscriptItem with Eq::{equal, not_equal}

///|
/// Only durable successful turn boundaries can back a Fork action.
pub fn TranscriptItem::fork_through(self : TranscriptItem) -> Int32? {
  match self.kind {
    Assistant(finished=true, end_sequence~, ..) => end_sequence
    Answer(_) => self.sequence
    _ => None
  }
}
