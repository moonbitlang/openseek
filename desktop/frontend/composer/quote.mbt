// Replies to selected text or Office content. A reply is part of a message:
// the component adds it to the prompt draft itself and, when asked, submits
// that draft through its ordinary submit, so a draft keeps one writer and one
// sender.

///|
const MessageInputId : String = "task"

///|
/// A reply with selected text or captured images, addressed to one composer.
pub(all) struct QuoteReply {
  identity : Identity
  content : ReplyContent
  images : Array[Image]
  // Submit the message once the reply is in it; otherwise it waits there.
  send : Bool
  // The composer runs one of these. It declines a reply it is not the
  // addressee of, and one that arrives while it is not editing a message; the
  // caller then still holds what was typed.
  accepted : @cmd.Cmd
  declined : @cmd.Cmd
}

///|
/// Office feedback already carries its comment in the structured selection.
pub(all) enum ReplyContent {
  Text(quote~ : String?, comment~ : String)
  PromptTemplate(String)
  OfficeSelection(String)
  Annotation(Mention)
  ReviewChanges(@mention_context.ReviewChanges, adding~ : Bool)
}

///|
/// The identity a quoted reply to this composer must carry, when the composer
/// is editing a message at all: a goal being edited is not one.
pub fn Input::quote_target(self : Input) -> Identity? {
  guard !self.presentation.disabled && self.goal.draft is None else {
    return None
  }
  Some(self.identity)
}

///|
// language = javascript
extern "js" fn set_textarea_selection_range(
  input : @dom.HTMLElement,
  start : Int32,
  end : Int32,
) -> Unit =
  #| (input, start, end) => {
  #|   if (input instanceof HTMLTextAreaElement) input.setSelectionRange(start, end)
  #| }

///|
/// UTF-16 offset range `(start, end)` of the first non-empty `【...】` or
/// `[...]` placeholder in `text`, including its brackets.
fn first_prompt_placeholder(text : String) -> (Int32, Int32)? {
  let mut best : (Int32, Int32)? = None
  for pair in [("【", "】"), ("[", "]")] {
    let (open, close) = pair
    let mut search_from = 0
    while text[search_from:].find(open) is Some(rel_open) {
      let open_idx = search_from + rel_open
      let after_open = open_idx + open.length()
      guard text[after_open:].find(close) is Some(rel_close) else { break }
      let end_idx = after_open + rel_close + close.length()
      if rel_close > 0 {
        match best {
          Some((best_start, _)) if open_idx >= best_start => ()
          _ => best = Some((open_idx, end_idx))
        }
        break
      }
      search_from = end_idx
    }
  }
  best
}

///|
/// Focus the message `<textarea>` and either highlight its first placeholder or
/// place the caret at the end of its text.
fn focus_textarea_selection(id : String, select_placeholder~ : Bool) -> Unit {
  guard @dom.document().get_element_by_id(id).to_option() is Some(element) &&
    element.matches("textarea") &&
    element.to_html_element() is Some(input) else {
    return
  }
  let value = input.get_property("value").to_option().unwrap_or("")
  input.focus_with_options(prevent_scroll=true)
  if select_placeholder && first_prompt_placeholder(value) is Some((start, end)) {
    input.set_scroll_top(0.0)
    set_textarea_selection_range(input, start, end)
  } else {
    let end = value.length()
    set_textarea_selection_range(input, end, end)
    input.set_scroll_top(input.get_scroll_height())
  }
}

///|
/// What replying to `text` with `comment` writes after a draft holding
/// `existing`: a Markdown block quote in its own paragraph, the comment when
/// there is one, then a blank line for whatever follows.
fn quote_insertion(
  existing : String,
  text : String,
  comment : String,
) -> String {
  let quote = text
    .trim()
    .split("\n")
    .map(line => {
      let line = line.trim_end()
      if line.is_empty() {
        ">"
      } else {
        "> \{line}"
      }
    })
    .join("\n")
  let lead = if existing.is_empty() || existing.has_suffix("\n\n") {
    ""
  } else if existing.has_suffix("\n") {
    "\n"
  } else {
    "\n\n"
  }
  let comment = comment.trim()
  if comment.is_empty() {
    "\{lead}\{quote}\n\n"
  } else {
    "\{lead}\{quote}\n\n\{comment}\n\n"
  }
}

///|
/// Take a quoted reply into the active prompt draft and, when it asks, submit
/// that draft as Enter would. A reply this composer is not the addressee of is
/// declined untouched.
fn Model::quote_replied(
  self : Model,
  entry : Entry,
  input : Input,
  reply : QuoteReply,
  emit : @cmd.Emit[Msg],
  action_emit : @cmd.Emit[Action],
) -> (Model, @cmd.Cmd) {
  guard input.quote_target() == Some(reply.identity) &&
    (reply.images.is_empty() || input.presentation.images_enabled) else {
    return (self, reply.declined)
  }
  if reply.content is PromptTemplate(template) {
    let trimmed = template.trim().to_owned()
    if trimmed.is_empty() {
      return (self, reply.declined)
    }
    let existing = entry.draft.task.trim().to_owned()
    if reply.send && !existing.is_empty() {
      guard input.shell_command(entry) is None else {
        return (self, reply.declined)
      }
      let (model, changed) = self.commit_entry_change(
        entry,
        {
          ..entry,
          draft: {
            ..entry.draft,
            task: "\{existing}\n\n\{trimmed}",
            images: [..entry.draft.images, ..reply.images],
          },
          completion: None,
          history_back: None,
        },
        @cmd.none,
        action_emit,
      )
      return (model, @cmd.batch([changed, reply.accepted, focus_message_end()]))
    }
    let (model, changed) = self.commit_entry_change(
      entry,
      {
        ..entry,
        draft: {
          ..entry.draft,
          task: trimmed,
          images: [..entry.draft.images, ..reply.images],
        },
        completion: None,
        history_back: None,
      },
      @cmd.none,
      action_emit,
    )
    let (model, submitted) = if reply.send {
      model.update(input, SubmitRequested, emit, action_emit)
    } else {
      (model, @cmd.none)
    }
    let focus = if reply.send &&
      model.active(input).pending_submission is Some(_) {
      if @mobile_shell.owns(Composer) && !@mobile_shell.composer_cloud_only() {
        @cmd.none
      } else {
        focus_message_end()
      }
    } else {
      focus_composer(select_placeholder=true)
    }
    return (model, @cmd.batch([changed, submitted, reply.accepted, focus]))
  }
  // A `!` draft is a shell command; a reply appended to it would run as one.
  guard input.shell_command(entry) is None else {
    return (self, reply.declined)
  }
  let insertion = match reply.content {
    PromptTemplate(_)
    | OfficeSelection(_)
    | Annotation(_)
    | ReviewChanges(_, ..) => ""
    Text(quote=Some(quote), comment~) =>
      quote_insertion(entry.draft.task, quote, comment)
    Text(quote=None, comment~) => {
      let comment = comment.trim().to_owned()
      if comment.is_empty() {
        ""
      } else {
        (if entry.draft.task.is_empty() { "" } else { "\n\n" }) +
        comment +
        "\n\n"
      }
    }
  }
  let task = entry.draft.task + insertion
  let draft = match reply.content {
    OfficeSelection(materialized) =>
      entry.draft.with_office_selection(Some(materialized))
    Annotation({ ref_: @mention_context.InteractiveAnswer(snapshot), .. }) =>
      entry.draft.with_artifact_snapshot(snapshot)
    Annotation(mention) => entry.draft.with_mention(mention)
    ReviewChanges(selection, adding~) =>
      entry.draft.with_review_changes(selection, adding~)
    Text(..) | PromptTemplate(_) => entry.draft
  }
  let (model, changed) = self.commit_entry_change(
    entry,
    {
      ..entry,
      draft: { ..draft, task, images: [..entry.draft.images, ..reply.images], },
      completion: None,
    },
    @cmd.none,
    action_emit,
  )
  let (model, submitted) = if reply.send {
    model.update(input, SubmitRequested, emit, action_emit)
  } else {
    (model, @cmd.none)
  }
  (model, @cmd.batch([changed, submitted, reply.accepted, focus_message_end()]))
}

///|
fn focus_composer(select_placeholder~ : Bool) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      if shell_editor_requests.val is Some(requests) {
        (requests.focus)()
      } else if !@mobile_shell.owns(Composer) ||
        @mobile_shell.composer_cloud_only() {
        focus_textarea_selection(MessageInputId, select_placeholder~)
      }
    },
    kind=@cmd.after_render,
  )
}

///|
/// Focus the message composer after its draft has rendered, preserving text.
pub fn focus_message_end() -> @cmd.Cmd {
  focus_composer(select_placeholder=false)
}
