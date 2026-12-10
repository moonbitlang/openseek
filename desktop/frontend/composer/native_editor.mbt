///|
/// The app shell owns the editing row while the selected chat is visible.
#derive(Eq)
pub(all) enum NativeEditorPresentation {
  Hidden
  Editing(sending~ : Bool)
}

///|
#derive(Eq)
priv struct NativeEditor {
  controls : EditorControls
  attach_label : String
  sending : Bool
}

///|
fn ActionIntent::native_control(self : ActionIntent) -> (String, String) {
  match self {
    SendPrompt => ("send", "send")
    RunShell => ("send", "shell")
    SendFeedback => ("send", "feedback")
    SteerRun => ("send", "steer")
    QueueInput => ("send", "queue")
    SaveQueuedInput => ("send", "saveQueue")
    StopRun => ("stop", "stop")
    SetGoal => ("goal", "setGoal")
  }
}

///|
impl ToJson for NativeEditor with fn to_json(self) {
  let editor = self.controls
  let actions : Array[Json] = []
  let attachments : Json = if editor.can_attach {
    actions.push({
      "id": "attach",
      "intent": "attach",
      "label": self.attach_label,
      "enabled": true,
    })
    {
      "accept": @image_input.picker_accept(allow_images=editor.allow_images),
      "maxBytes": @image_input.MaxDocumentBytes.max(@protocol.MaxImageBytes),
    }
  } else {
    Json::null()
  }
  for action in editor.actions {
    let (button, intent) = action.intent.native_control()
    actions.push({
      "id": button,
      "intent": intent,
      "label": action.title,
      "enabled": !action.disabled,
    })
  }
  {
    "text": editor.value,
    "placeholder": editor.placeholder,
    "disabled": editor.disabled,
    "sending": self.sending,
    "goal": editor.goal_mode,
    "completion": editor.menu_open,
    "prediction": editor.prediction,
    "history": editor.history,
    "attachments": attachments,
    "actions": actions,
  }
}

///|
extern "js" fn native_editor_publisher(
  edit : (String, () -> Unit) -> Unit,
  key : (String) -> Bool,
  activate : (String) -> Bool,
  attach : (FixedArray[@image_input.BrowserFile], (Bool) -> Unit) -> Unit,
) -> (String, String) -> Unit =
  #| (edit, key, activate, attach) => {
  #|   const commands = {edit, key, activate, attach};
  #|   return (owner, json) => window.consoleComposerV1.present(owner, json, commands);
  #| }

///|
extern "js" fn hide_native_editor() -> Unit =
  #| () => window.consoleComposerV1.hide()

///|
priv suberror NativeEditorBinding {
  NativeEditorBinding(NativeEditor)
}

///|
fn Entry::native_editor_subscription(
  self : Entry,
  input : Input,
  locale : @i18n.Locale,
  sending~ : Bool,
  emit : @cmd.Emit[Msg],
) -> @sub.Sub {
  @sub.custom_sub(
    "native-composer",
    Local,
    NativeEditorBinding({
      controls: self.editor_controls(locale, input),
      attach_label: ui(locale, AttachImages),
      sending,
    }),
    (payload, scheduler) => {
      guard payload is NativeEditorBinding(initial) else { return None }
      let mut current = initial
      fn command(msg : Msg) -> @cmd.Cmd {
        let editor = current.controls
        emit(NativeControl(editor.identity, goal=editor.goal_mode, msg))
      }
      let publish = native_editor_publisher(
        (text, rendered) => {
          scheduler.add(
            @cmd.batch([
              command(TextChanged(text)),
              @cmd.custom_cmd(_ => rendered(), kind=@cmd.after_render),
            ]),
          )
        },
        key => {
          guard current.controls.key_message(
              key,
              plain=true,
              submit=key == "Enter",
            )
            is Some(msg) else {
            return false
          }
          scheduler.add(command(msg))
          true
        },
        intent => {
          for action in current.controls.actions {
            if action.intent.native_control().1 == intent && !action.disabled {
              scheduler.add(
                command(ActionPressed(current.controls.identity, action.intent)),
              )
              return true
            }
          }
          false
        },
        (files, accepted) => {
          let editor = current.controls
          guard editor.can_attach else { return accepted(false) }
          scheduler.add(
            @cmd.batch([
              @image_input.read_files(
                files,
                allow_images=editor.allow_images,
                editor.image_events(emit),
              ),
              @cmd.custom_cmd(_ => accepted(true), kind=@cmd.after_render),
            ]),
          )
        },
      )
      fn present(editor : NativeEditor) -> Unit {
        let controls = editor.controls
        let mode = if controls.goal_mode { "goal:" } else { "message:" }
        publish(
          mode + controls.identity.message_owner_key(),
          ToJson::to_json(editor).stringify(),
        )
      }
      present(initial)
      Some({
        unload: _ => hide_native_editor(),
        update_tagger: next => {
          if next is NativeEditorBinding(updated) && updated != current {
            current = updated
            present(updated)
          }
        },
      })
    },
  )
}
