///|
priv struct EditorSink {
  present : (String, NativeEditor) -> Unit
  close : () -> Unit
}

///|
priv struct PendingEdit {
  draft : @mobile_shell.DraftRevision
  waiters : Array[(Bool) -> Unit]
}

///|
// language = javascript
extern "js" fn editor_path() -> String =
  #|() => location.pathname

///|
// language = javascript
extern "js" fn attachment_file(
  name : String,
  mime : String,
  base64 : String,
) -> @js.Nullable[@image_input.BrowserFile] =
  #|(name, mime, base64) => {
  #|  try {
  #|    const bytes = Uint8Array.fromBase64 ? Uint8Array.fromBase64(base64) :
  #|      Uint8Array.from(atob(base64), ch => ch.charCodeAt(0));
  #|    return new File([bytes], name, {type: mime});
  #|  } catch { return null; }
  #|}

///|
priv struct EditorRequests {
  focus : () -> Unit
  open_picker : (Identity, NativePicker) -> @cmd.Cmd
}

///|
let shell_editor_requests : Ref[EditorRequests?] = Ref(None)

///|
fn native_editor_sink(
  edit : (String, () -> Unit) -> Unit,
  key : (String) -> Bool,
  activate : (String) -> Bool,
  control : (Msg) -> Unit,
  attach : (FixedArray[@image_input.BrowserFile], (Bool) -> Unit) -> Unit,
) -> EditorSink {
  let mut editor : NativeEditor? = None
  let mut owner = ""
  let mut path = ""
  let mut token = ""
  let mut revision = 0
  let mut acknowledged = 0
  let mut visible = false
  let mut panel : (String, NativeControls, @mobile_shell.Form[Msg])? = None
  let mut pending : PendingEdit? = None
  let batches : Map[String, Array[@image_input.BrowserFile]] = Map([])
  fn resolve(rendered : Bool) -> Unit {
    let previous = pending
    pending = None
    if previous is Some(p) {
      for waiter in p.waiters {
        waiter(rendered)
      }
    }
  }
  fn replace_owner() -> Unit {
    token = @uuid.mint()
    revision = 0
    acknowledged = 0
    batches.clear()
    panel = None
    resolve(false)
  }
  fn publish() -> Unit {
    if editor is Some(current) && ToJson::to_json(current) is Object(fields) {
      fields["token"] = Json::string(token)
      fields["revision"] = ToJson::to_json(acknowledged)
      fields["covered"] = ToJson::to_json(!visible)
      @mobile_shell.state(Composer, Json::object(fields))
      if visible && current.accessories is Some(controls) {
        if panel is Some((_, previous, _)) && previous == controls {
          return
        }
        let snapshot = @uuid.mint()
        let form = controls.form()
        panel = Some((snapshot, controls, form))
        @mobile_shell.state(ComposerControls, {
          "editorToken": token,
          "token": snapshot,
          "items": form.items,
          "images": controls.images.map(image => image.url),
        })
      } else {
        @mobile_shell.state(ComposerControls, Json::null())
      }
    }
  }
  fn available(id : String) -> Bool {
    editor is Some(_) &&
    id == token &&
    path == editor_path() &&
    visible &&
    @mobile_shell.allows(Composer)
  }
  let stop = @mobile_shell.composer.bind(
    (cmd, finish) => {
      let id = cmd.token
      guard available(id) && editor is Some(current) else { return false }
      fn done(ok : Bool) -> Unit {
        finish(if ok { Completed } else { Rejected })
      }
      fn read_file(
        file : @mobile_shell.Attachment,
      ) -> @image_input.BrowserFile? {
        attachment_file(file.name, file.mime, file.base64).to_option()
      }
      match cmd.action {
        InvalidPick(batch~) => {
          batches.remove(batch)
          false
        }
        DiscardFiles(batch~) => {
          guard batches.contains(batch) else { return false }
          batches.remove(batch)
          done(true)
          true
        }
        Paste(file) => {
          guard current.controls.can_attach && read_file(file) is Some(item) else {
            return false
          }
          attach([item], done)
          true
        }
        PickFile(batch~, file~, last~) => {
          guard current.controls.can_attach else { return false }
          let files = batches.get(batch).unwrap_or([])
          batches.remove(batch)
          guard read_file(file) is Some(item) else { return false }
          files.push(item)
          if last {
            attach(FixedArray::makei(files.length(), i => files[i]), done)
          } else {
            batches[batch] = files
            done(true)
          }
          true
        }
        Draft(draft, action) => {
          guard draft.revision >= revision else { return false }
          // A stale button must not replace the draft while we wait for the
          // committed text. Its intent can change (e.g. Send becomes Queue).
          let execute : (EditorControls) -> Bool = match action {
            Edit => _ => true
            Control(snapshot~, id=button) => {
              guard panel is Some((active, _, form)) &&
                active == snapshot &&
                form.resolve(button, None) is Some(msg) else {
                return false
              }
              // Committing marked text can replace a completion or invalidate an action.
              _ => {
                guard panel is Some((fresh, _, _)) && fresh == snapshot else {
                  return false
                }
                control(msg)
                true
              }
            }
            Key(k) => controls => !controls.disabled && key(k)
            Activate(button~, intent~) => {
              guard current.controls.actions.any(a => {
                a.intent.native_control() == (button, intent)
              }) else {
                return false
              }
              _ => activate(intent)
            }
          }
          // UIKit includes committed marked text in the action itself. Both an
          // edit and a Return for that revision wait for the same Rabbita render.
          fn after_render(rendered : Bool) -> Unit {
            guard rendered &&
              available(id) &&
              draft.revision == revision &&
              editor is Some(latest) &&
              latest.controls.value == draft.text else {
              return done(false)
            }
            done(execute(latest.controls))
          }
          if draft.revision == revision {
            if pending is Some(p) {
              guard p.draft.text == draft.text else { return false }
              p.waiters.push(after_render)
            } else {
              after_render(true)
            }
          } else {
            resolve(false)
            revision = draft.revision
            if current.controls.disabled {
              // UIKit may have sent this edit before the disabled state arrived.
              // Echo the authoritative draft at its revision so UIKit can restore it.
              acknowledged = revision
              publish()
              return false
            }
            pending = Some({ draft, waiters: [after_render], })
            edit(draft.text, () => {
              if id == token && revision == draft.revision && pending is Some(_) {
                acknowledged = revision
                publish()
                resolve(true)
              }
            })
          }
          true
        }
      }
    },
    on_visibility=exposed => {
      visible = exposed
      replace_owner()
      publish()
    },
  )
  shell_editor_requests.val = Some({
    focus: () => {
      guard available(token) &&
        editor is Some(current) &&
        !current.controls.disabled else {
        return
      }
      ignore(
        @mobile_shell.event(Composer, { "event": "focus", "token": token }),
      )
    },
    open_picker: (identity, picker) => {
      // Publish the draft without its slash token before opening the picker.
      let origin = token
      @cmd.custom_cmd(
        _ => {
          guard available(origin) &&
            editor is Some(current) &&
            current.controls.identity == identity &&
            !current.controls.disabled else {
            return
          }
          ignore(
            @mobile_shell.event(ComposerPickers, {
              "event": "open",
              "editorToken": origin,
              "id": picker.id(),
            }),
          )
        },
        kind=@cmd.after_render,
      )
    },
  })
  {
    present: (next_owner, next) => {
      let next_path = editor_path()
      if owner != next_owner || path != next_path {
        owner = next_owner
        path = next_path
        replace_owner()
      }
      editor = Some(next)
      // The edit callback publishes the rendered draft with its acknowledged
      // revision before resolving commands waiting on that revision.
      if pending is Some(p) &&
        !next.controls.disabled &&
        p.draft.text == next.controls.value {
        return
      }
      publish()
    },
    close: () => {
      stop()
      editor = None
      replace_owner()
      shell_editor_requests.val = None
      @mobile_shell.state(Composer, Json::null())
      @mobile_shell.state(ComposerControls, Json::null())
    },
  }
}
