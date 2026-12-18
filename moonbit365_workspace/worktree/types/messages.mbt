///|
/// `worktree.list` names the workspace whose registry to read.
#derive(Debug, Eq)
pub(all) struct WorktreeListPayload {
  workspace : String
}

///|
/// `worktree.create` names the workspace and the OpenSeek conversation session
/// that owns it. Creation is the binding, and `session` doubles as the
/// idempotency key for retries. The host generates the worktree's name and
/// returns it in the reply.
#derive(Debug, Eq)
pub(all) struct WorktreeCreatePayload {
  workspace : String
  session : String
}

///|
pub impl FromJson for WorktreeCreatePayload with fn from_json(json, path) {
  guard json is Object(fields) else {
    raise JsonDecodeError((path, "expected worktree creation payload"))
  }
  let object = JsonObject::of(fields, path)
  let workspace = object.required_string("workspace")
  let session = object.required_string("session")
  { workspace, session, }
}

///|
pub impl ToJson for WorktreeCreatePayload with fn to_json(self) {
  { "workspace": Json(self.workspace), "session": Json(self.session) }
}

///|
/// `worktree.remove` — `force` discards uncommitted changes in the checkout;
/// the branch survives either way.
#derive(Debug, Eq)
pub struct WorktreeRemovePayload {
  workspace : String
  name : String
  force : Bool?
}

///|
/// One workspace's worktree list changed; sidebars re-join their name chips
/// and pickers refresh — the `workspace.changed` pattern, keyed by the
/// workspace the list belongs to.
#derive(Debug, Eq)
pub(all) struct WorktreeChangedPayload {
  workspace : String
  worktrees : Array[WorktreeInfo]
}

///|
pub extend WorktreeChangedPayload with ToJson::{to_json}

///|
pub extend WorktreeCreatePayload with ToJson::{to_json}

///|
pub extend WorktreeListPayload with ToJson::{to_json}

///|
pub extend WorktreeRemovePayload with ToJson::{to_json}

///|
pub impl FromJson for WorktreeListPayload with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "WorktreeListPayload")
  {
    workspace: @json.from_json(
      object.required_json("workspace"),
      path=path.add_key("workspace"),
    ),
  }
}

///|
pub impl ToJson for WorktreeListPayload with fn to_json(self) {
  { "workspace": Json(self.workspace) }
}

///|
pub impl FromJson for WorktreeRemovePayload with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "WorktreeRemovePayload")
  {
    workspace: @json.from_json(
      object.required_json("workspace"),
      path=path.add_key("workspace"),
    ),
    name: @json.from_json(
      object.required_json("name"),
      path=path.add_key("name"),
    ),
    force: match object.optional_json("force") {
      None => None
      Some(value) => Some(@json.from_json(value, path=path.add_key("force")))
    },
  }
}

///|
pub impl ToJson for WorktreeRemovePayload with fn to_json(self) {
  let fields : Map[String, Json] = Map([])
  fields["workspace"] = Json(self.workspace)
  fields["name"] = Json(self.name)
  if self.force is Some(value) {
    fields["force"] = Json(value)
  }
  Json(fields)
}

///|
pub impl FromJson for WorktreeChangedPayload with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "WorktreeChangedPayload")
  {
    workspace: @json.from_json(
      object.required_json("workspace"),
      path=path.add_key("workspace"),
    ),
    worktrees: @json.from_json(
      object.required_json("worktrees"),
      path=path.add_key("worktrees"),
    ),
  }
}

///|
pub impl ToJson for WorktreeChangedPayload with fn to_json(self) {
  { "workspace": Json(self.workspace), "worktrees": Json(self.worktrees) }
}
