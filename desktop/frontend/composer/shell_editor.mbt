///|
priv struct EditorSink {
  present : (String, NativeEditor) -> Unit
  close : () -> Unit
}

///|
priv struct DraftRevision {
  text : String
  revision : Int32
}

///|
impl FromJson for DraftRevision with fn from_json(json, path) {
  guard json is { "text": String(text), "revision": revision, .. } else {
    raise @json.JsonDecodeError((path, "expected a composer draft revision"))
  }
  { text, revision: @json.from_json(revision, path=path.add_key("revision")), }
}

///|
priv struct PendingEdit {
  draft : DraftRevision
  waiters : Array[(Bool) -> Unit]
}

///|
extern "js" fn editor_path() -> String =
  #|() => location.pathname

///|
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
priv struct PickedFile {
  batch : String
  file : Json
  last : Bool
}

///|
impl FromJson for PickedFile with fn from_json(json, path) {
  guard json is { "batch": String(batch), "file": file, "last": last, .. } else {
    raise @json.JsonDecodeError((path, "expected a picked file"))
  }
  // receive_attachment validates the file after removing its batch so that
  // a malformed item discards the whole selection.
  { batch, file, last: @json.from_json(last, path=path.add_key("last")), }
}

///|
/// Only a complete picker selection is submitted to the shared file reader.
/// Paste represents one standalone file and never joins a picker batch.
fn receive_attachment(
  cmd : @mobile_shell.Command,
  batches : Map[String, Array[@image_input.BrowserFile]],
  attach : (FixedArray[@image_input.BrowserFile], (Bool) -> Unit) -> Unit,
  done : (Bool) -> Unit,
) -> Bool {
  let (file, batch, last) = if cmd.action == "pickFile" {
    let part : PickedFile = @json.from_json(cmd.data) catch {
      _ => return false
    }
    (part.file, Some(part.batch), part.last)
  } else {
    (cmd.data, None, true)
  }
  let files = batch.bind(id => batches.get(id)).unwrap_or([])
  if batch is Some(id) {
    batches.remove(id)
  }
  guard file
    is {
      "name": String(name),
      "type": String(mime),
      "base64": String(data),
      ..
    } &&
    attachment_file(name, mime, data).to_option() is Some(item) else {
    return false
  }
  files.push(item)
  if last {
    attach(FixedArray::makei(files.length(), i => files[i]), done)
  } else if batch is Some(id) {
    batches[id] = files
    done(true)
  }
  true
}

///|
let shell_editor_focus : Ref[(() -> Unit)?] = Ref(None)

///|
fn native_editor_sink(
  edit : (String, () -> Unit) -> Unit,
  key : (String) -> Bool,
  activate : (String) -> Bool,
  attach : (FixedArray[@image_input.BrowserFile], (Bool) -> Unit) -> Unit,
) -> EditorSink {
  guard @mobile_shell.owns(Composer) else {
    let publish = native_editor_publisher(edit, key, activate, attach)
    return {
      present: (owner, editor) => {
        publish(owner, ToJson::to_json(editor).stringify())
      },
      close: hide_native_editor,
    }
  }
  let mut editor : NativeEditor? = None
  let mut owner = ""
  let mut path = ""
  let mut token = ""
  let mut revision = 0
  let mut acknowledged = 0
  let mut visible = false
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
    resolve(false)
  }
  fn publish() -> Unit {
    if editor is Some(current) && ToJson::to_json(current) is Object(fields) {
      fields["token"] = Json::string(token)
      fields["revision"] = ToJson::to_json(acknowledged)
      fields["covered"] = ToJson::to_json(!visible)
      @mobile_shell.state(Composer, Json::object(fields))
    }
  }
  fn available(id : String) -> Bool {
    editor is Some(_) &&
    id == token &&
    path == editor_path() &&
    visible &&
    @mobile_shell.allows(Composer)
  }
  let stop = @mobile_shell.bind(
    Composer,
    (cmd, finish) => {
      guard cmd.data is { "token": String(id), .. } &&
        available(id) &&
        editor is Some(current) else {
        return false
      }
      fn done(ok : Bool) -> Unit {
        finish(if ok { Completed } else { Rejected })
      }
      match cmd.action {
        "discardFiles" => {
          guard cmd.data is { "batch": String(batch), .. } &&
            batches.contains(batch) else {
            return false
          }
          batches.remove(batch)
          done(true)
          true
        }
        "paste" | "pickFile" =>
          current.controls.can_attach &&
          receive_attachment(cmd, batches, attach, done)
        "edit" | "key" | "send" | "goal" | "stop" => {
          let draft : DraftRevision = @json.from_json(cmd.data) catch {
            _ => return false
          }
          guard draft.revision >= revision else { return false }
          // A stale button must not replace the draft while we wait for the
          // committed text. Its intent can change (e.g. Send becomes Queue).
          let execute : (EditorControls) -> Bool = match
            (cmd.action, cmd.data) {
            ("edit", _) => _ => true
            ("key", { "key": String(k), .. }) =>
              controls => !controls.disabled && key(k)
            (button, { "intent": String(intent), .. }) if current.controls.actions.any(a => {
                  a.intent.native_control() == (button, intent)
                },
              ) => _ => activate(intent)
            _ => return false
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
        _ => false
      }
    },
    on_visibility=exposed => {
      visible = exposed
      replace_owner()
      publish()
    },
  )
  shell_editor_focus.val = Some(() => {
    guard available(token) &&
      editor is Some(current) &&
      !current.controls.disabled else {
      return
    }
    @mobile_shell.event(Composer, { "event": "focus", "token": token })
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
      publish()
    },
    close: () => {
      stop()
      editor = None
      replace_owner()
      shell_editor_focus.val = None
      @mobile_shell.state(Composer, Json::null())
    },
  }
}
