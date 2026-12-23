///|
/// A query is read-only unless the user requested recovery of a missing folder.
#derive(Debug, Eq)
pub(all) struct ConversationWorkspacePayload {
  session : String
  recreate : Bool
}

///|
/// Use workspace for session requests and directory for file operations.
/// A new draft has no directory yet. Missing means the directory was lost.
#derive(Debug, Eq)
pub(all) struct ConversationWorkspaceReply {
  workspace : String
  directory : String?
  missing : Bool
  shared : Bool
}

///|
pub impl FromJson for ConversationWorkspacePayload with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "conversation workspace payload")
  {
    session: object.required_string("session"),
    recreate: object.optional_bool("recreate").unwrap_or(false),
  }
}

///|
pub impl ToJson for ConversationWorkspacePayload with fn to_json(self) {
  { "session": self.session, "recreate": self.recreate }
}

///|
pub impl FromJson for ConversationWorkspaceReply with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "conversation workspace reply")
  {
    workspace: object.required_string("workspace"),
    directory: object.optional_string("directory"),
    missing: object.required_bool("missing"),
    shared: object.required_bool("shared"),
  }
}

///|
pub impl ToJson for ConversationWorkspaceReply with fn to_json(self) {
  {
    "workspace": self.workspace,
    "directory": self.directory.map_or(Json::null(), value => Json(value)),
    "missing": self.missing,
    "shared": self.shared,
  }
}

///|
pub extend ConversationWorkspacePayload with ToJson::{to_json}

///|
pub extend ConversationWorkspaceReply with ToJson::{to_json}
