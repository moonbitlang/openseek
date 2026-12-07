// Typed contract for renaming OpenSeek conversations. Rename is a regular
// remote-capable operation because the selected row may belong to a connected
// device rather than the local desktop host.

///|
#derive(Debug, Eq)
pub(all) struct SessionRenamePayload {
  session : String
  workspace : String
  title : String
}

///|
pub impl FromJson for SessionRenamePayload with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "session rename payload")
  {
    session: object.required_string("session"),
    workspace: object.required_string("workspace"),
    title: object.required_string("title"),
  }
}

///|
pub impl ToJson for SessionRenamePayload with fn to_json(self) {
  { "session": self.session, "workspace": self.workspace, "title": self.title }
}

///|
pub extend SessionRenamePayload with ToJson::{to_json}
