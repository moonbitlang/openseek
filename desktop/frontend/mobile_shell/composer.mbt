///|
pub struct DraftRevision {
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
pub(all) enum DraftAction {
  Edit
  Key(String)
  Control(snapshot~ : String, id~ : String)
  Activate(button~ : String, intent~ : String)
}

///|
pub struct Attachment {
  name : String
  mime : String
  base64 : String
}

///|
impl FromJson for Attachment with fn from_json(json, path) {
  guard json
    is {
      "name": String(name),
      "type": String(mime),
      "base64": String(base64),
      ..
    } else {
    raise @json.JsonDecodeError((path, "expected a composer attachment"))
  }
  { name, mime, base64, }
}

///|
pub(all) enum ComposerAction {
  Draft(DraftRevision, DraftAction)
  Paste(Attachment)
  PickFile(batch~ : String, file~ : Attachment, last~ : Bool)
  DiscardFiles(batch~ : String)
  InvalidPick(batch~ : String)
}

///|
pub struct ComposerCommand {
  token : String
  action : ComposerAction
}

///|
pub let composer : Endpoint[ComposerCommand] = {
  domain: Composer,
  decode: (name, data) => {
    guard data is { "token": String(token), .. } && !token.is_blank() else {
      return None
    }
    let action : ComposerAction = match (name, data) {
      ("discardFiles", { "batch": String(batch), .. }) if !batch.is_blank() =>
        DiscardFiles(batch~)
      ("paste", _) => Paste(@json.from_json(data)) catch { _ => return None }
      ("pickFile", { "batch": String(batch), .. }) if !batch.is_blank() =>
        // Even a malformed item must clear its partial batch, but only
        // after the editor has verified that the token still owns it.
        match data {
          { "file": file, "last": last, .. } =>
            PickFile(
              batch~,
              file=@json.from_json(file),
              last=@json.from_json(last),
            ) catch {
              _ => InvalidPick(batch~)
            }
          _ => InvalidPick(batch~)
        }
      _ => {
        let intent : DraftAction = match (name, data) {
          ("edit", _) => Edit
          ("control", { "snapshot": String(snapshot), "id": String(id), .. }) if !snapshot.is_blank() &&
            !id.is_blank() => Control(snapshot~, id~)
          ("key", { "key": String(key), .. }) if key
            is ("Enter" | "Tab" | "Escape" | "ArrowUp" | "ArrowDown") =>
            Key(key)
          ("send" | "goal" | "stop", { "intent": String(intent), .. }) if !intent.is_empty() =>
            Activate(button=name, intent~)
          _ => return None
        }
        let draft : DraftRevision = @json.from_json(data) catch {
          _ => return None
        }
        guard draft.revision >= 0 else { return None }
        Draft(draft, intent)
      }
    }
    Some({ token, action, })
  },
}
