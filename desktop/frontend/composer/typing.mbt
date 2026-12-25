// Typing in the browser textarea stays off the Rabbita scheduler. Every
// command an event handler hands to Rabbita, `@cmd.none` included, makes the
// next animation frame re-render the whole app and diff the whole document.
// In the desktop app that frame was most of a keystroke's main-thread work.
//
// The listeners below replace the textarea's Rabbita `input` and `keydown`
// handlers. When `TextChanged` would change nothing but the entry's text, the
// edit is held in `Typing` instead of sent. The Model takes held text before
// its next message, and every render shows the Model with it applied, so
// views, messages and the textarea agree on the text. Other edits, such as
// one that opens a completion menu, empties the draft or edits a recalled
// prompt, still send `TextChanged`.

///|
/// Text typed into the textarea that the Model has not taken yet. It belongs
/// to `owner`'s entry as of `changes` entry changes; a Model past those, such
/// as one that retired the entry, has nothing to apply it to.
priv struct TypedText {
  owner : @interop.ConversationIdentity
  changes : Int32
  goal : Bool
  text : String
}

///|
/// The component's typing state, shared by its listeners, update and view.
priv struct Typing {
  mut typed : TypedText?
  // What a keystroke is checked against: the latest Model, Input and locale
  // the update or the view saw.
  mut latest : (Model, Input, @i18n.Locale)?
  // The textarea value of the last render, as Rabbita last wrote it.
  mut rendered : String?
  // The textarea holds typed text that no render has written. A render
  // writes the value only when it differs from the previous render's.
  mut unwritten : Bool
}

///|
fn Typing::new() -> Typing {
  { typed: None, latest: None, rendered: None, unwritten: false, }
}

///|
/// The Model with `typed` applied to its owner's entry: the Model that
/// `TextChanged` would have produced for that keystroke.
fn Model::with_typed(self : Model, typed : TypedText?) -> Model {
  guard typed is Some(typed) && typed.changes == self.applied_changes else {
    return self
  }
  let entries = self.entries.map(entry => {
    if entry.owner != typed.owner {
      entry
    } else if typed.goal {
      { ..entry, goal_draft: Some(typed.text), }
    } else {
      { ..entry, draft: { ..entry.draft, task: typed.text, }, }
    }
  })
  { ..self, entries, }
}

///|
/// The textarea's value for this entry.
fn Entry::textarea_value(self : Entry, input : Input) -> String {
  if input.goal.draft is Some(_) {
    self.goal_draft.unwrap_or("")
  } else {
    self.draft.task
  }
}

///|
/// `value` as `TypedText` when `TextChanged(value)` would change only the
/// active entry's text and nothing a render shows besides the textarea value.
/// `None` means the edit must go through `TextChanged`.
fn Model::typed(
  self : Model,
  input : Input,
  locale : @i18n.Locale,
  value : String,
) -> TypedText? {
  // The stored entry must already be the reconciled one, so applying the
  // text to it equals the update's `with_entry` of the edited entry.
  guard !input.presentation.disabled &&
    self.applied_changes == input.entry_changes.length() else {
    return None
  }
  let entry = self.active(input)
  guard self.entries.search_by(stored => stored.owner == entry.owner)
    is Some(index) &&
    self.entries[index] == entry else {
    return None
  }
  let goal = input.goal.draft is Some(_)
  // A trigger opens a completion menu or starts a file index.
  guard goal || Trigger::parse(value, inline_markers="$#@") is None else {
    return None
  }
  // `TextChanged` clears these.
  guard !(entry.feedback is Some(Submitted(_) | Failed(_, held=None))) else {
    return None
  }
  let (next, _) = entry.edited(input, value, @cmd.Emit(_ => @cmd.none))
  let unchanged = if goal {
    { ..next, goal_draft: entry.goal_draft, }
  } else {
    { ..next, draft: { ..next.draft, task: entry.draft.task, }, }
  }
  guard unchanged == entry && next.holds_draft() == entry.holds_draft() else {
    return None
  }
  let before = entry.editor_controls(locale, input)
  let after = next.editor_controls(locale, input)
  // The textarea's empty-message attribute follows the value's emptiness.
  guard before.value.is_empty() == after.value.is_empty() &&
    { ..after, value: before.value, } == before &&
    next.followup(input, after) == entry.followup(input, before) else {
    return None
  }
  Some({ owner: entry.owner, changes: self.applied_changes, goal, text: value, })
}

///|
/// The Model a message is applied to: the stored one plus the typed text,
/// which the Model now owns.
fn Typing::take(self : Typing, model : Model) -> Model {
  let typed = self.typed
  self.typed = None
  model.with_typed(typed)
}

///|
/// The Model a render shows.
fn Typing::shown(self : Typing, model : Model) -> Model {
  model.with_typed(self.typed)
}

///|
/// Record what a render writes into the textarea.
fn Typing::render(self : Typing, model : Model, input : Input) -> Unit {
  let value = model.active(input).textarea_value(input)
  if self.rendered != Some(value) {
    self.unwritten = false
  }
  self.rendered = Some(value)
}

///|
/// Hold one textarea edit. Returns false when it must go through
/// `TextChanged`.
fn Typing::input(self : Typing, value : String) -> Bool {
  guard self.latest is Some((model, input, locale)) &&
    self.shown(model).typed(input, locale, value) is Some(typed) else {
    return false
  }
  self.typed = Some(typed)
  self.unwritten = true
  true
}

///|
/// The message a keydown in the textarea sends, if any. Keys that send
/// nothing, such as typed characters, schedule no render.
fn Typing::keydown(self : Typing, event : @dom.KeyboardEvent) -> Msg? {
  guard @mobile_shell.conversation_exposed() else {
    event.prevent_default()
    return None
  }
  guard self.latest is Some((model, input, locale)) else { return None }
  let key = event.key()
  let message = self
    .shown(model)
    .active(input)
    .editor_controls(locale, input)
    .key_message(
      key,
      plain=!(event.shift_key() ||
        event.alt_key() ||
        event.ctrl_key() ||
        event.meta_key() ||
        event.is_composing()),
      submit=is_submit_shortcut(event),
      at_edge=() => caret_at_edge(MessageInputId, up=key == "ArrowUp"),
    )
  if message is Some(_) {
    event.prevent_default()
  }
  message
}

///|
/// After an update that took typed text, a render writes the textarea only if
/// its value differs from the last render's. When the update returned the
/// text to that value, the textarea still holds the typed text; write the
/// Model's value after the render.
fn Typing::sync(self : Typing) -> @cmd.Cmd {
  guard self.unwritten else { return @cmd.none }
  @cmd.custom_cmd(kind=@cmd.after_render, _ => {
    guard self.typed is None && self.latest is Some((model, input, _)) else {
      return
    }
    self.unwritten = false
    let value = model.active(input).textarea_value(input)
    guard @dom.document().get_element_by_id(MessageInputId).to_option()
      is Some(textarea) &&
      textarea.get_property("value").to_option() != Some(value) else {
      return
    }
    textarea.set_property("value", @js.Value::cast_from(value))
  })
}

///|
/// The value of an `input` event from the composer's textarea.
// language = javascript
extern "js" fn message_input_value(
  event : @dom.Event,
  id : String,
) -> @js.Nullable[String] =
  #|(event, id) => {
  #|  const target = event.target
  #|  return target instanceof HTMLTextAreaElement && target.id === id
  #|    ? target.value
  #|    : null
  #|}

///|
// language = javascript
extern "js" fn is_message_input(event : @dom.Event, id : String) -> Bool =
  #|(event, id) => event.target instanceof HTMLTextAreaElement && event.target.id === id

///|
priv suberror TypingSubscription {
  TypingSubscription(Typing, @cmd.Emit[Msg])
}

///|
/// The textarea's `input` and `keydown` listeners. They schedule a message
/// only when the Model has to see it now.
fn Typing::subscription(self : Typing, emit : @cmd.Emit[Msg]) -> @sub.Sub {
  @sub.custom_sub("composer-typing", Local, TypingSubscription(self, emit), (
    payload,
    scheduler,
  ) => {
    guard payload is TypingSubscription(typing, emit) else { return None }
    let mut emit = emit
    let target = @dom.document().as_event_target()
    let on_input : @dom.Listener = event => {
      guard message_input_value(event, MessageInputId).to_option()
        is Some(value) else {
        return
      }
      if !typing.input(value) {
        scheduler.add(emit(TextChanged(value)))
      }
    }
    // Bubbling, as the textarea's own handler did: the app's shortcut
    // listener stops its chords during capture.
    let on_keydown : @dom.Listener = event => {
      guard is_message_input(event, MessageInputId) &&
        !event.get_default_prevented() &&
        event.to_keyboard_event() is Some(keyboard) &&
        typing.keydown(keyboard) is Some(message) else {
        return
      }
      scheduler.add(emit(message))
    }
    target.add_event_listener("input", on_input)
    target.add_event_listener("keydown", on_keydown)
    Some({
      unload: _ => {
        target.remove_event_listener("input", on_input)
        target.remove_event_listener("keydown", on_keydown)
      },
      update_tagger: payload => {
        if payload is TypingSubscription(_, next) {
          emit = next
        }
      },
    })
  })
}
