///|
/// The expected, recoverable refusal from `session.archive`: the bound
/// checkout is dirty, so the caller must explicitly retry with `force` before
/// any local-only work may be discarded. `dirty_paths` is a bounded preview;
/// `dirty_path_count` is the complete number of porcelain status rows.
#derive(Debug, Eq)
pub(all) struct ArchiveNeedsForceReply {
  worktree : String
  dirty_paths : Array[String]
  dirty_path_count : Int32
}

///|
/// The worktree checkout that goes with a deleted conversation, and what its
/// removal discards. `dirty_paths` is a bounded preview of the checkout's
/// uncommitted and untracked paths and `dirty_path_count` their complete
/// number; both are empty for a clean checkout, whose ignored files are
/// removed all the same.
#derive(Debug, Eq)
pub(all) struct CheckoutRemoval {
  worktree : String
  dirty_paths : Array[String]
  dirty_path_count : Int32
}

///|
pub impl ToJson for CheckoutRemoval with fn to_json(self) {
  {
    "worktree": self.worktree,
    "dirty_paths": self.dirty_paths,
    "dirty_path_count": self.dirty_path_count,
  }
}

///|
pub impl FromJson for CheckoutRemoval with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "CheckoutRemoval")
  {
    worktree: @json.from_json(
      object.required_json("worktree"),
      path=path.add_key("worktree"),
    ),
    dirty_paths: @json.from_json(
      object.required_json("dirty_paths"),
      path=path.add_key("dirty_paths"),
    ),
    dirty_path_count: @json.from_json(
      object.required_json("dirty_path_count"),
      path=path.add_key("dirty_path_count"),
    ),
  }
}

///|
/// One worktree as ops report it: the registry entry plus its derived checkout
/// path and whether that directory still exists on disk. `sessions` are the
/// OpenSeek conversations bound to it.
#derive(Debug, Eq)
pub(all) struct WorktreeInfo {
  name : String
  // Legacy placement branch; detached placements omit it. Live HEAD is read
  // through git.branch, including branches the user creates after placement.
  branch : String?
  base : String
  sessions : Array[String]
  path : String
  present : Bool
}

///|
pub impl FromJson for WorktreeInfo with fn from_json(json, path) {
  guard json is Object(fields) else {
    raise JsonDecodeError((path, "expected worktree info"))
  }
  let object = JsonObject::of(fields, path)
  let name = object.required_string("name")
  let branch = object.optional_string("branch")
  if branch is Some(branch) && branch.is_empty() {
    raise JsonDecodeError((path, "worktree branch must not be empty"))
  }
  let base = object.required_string("base")
  let sessions = object.required_string_array("sessions")
  let checkout_path = object.required_string("path")
  let present = object.required_bool("present")
  { name, branch, base, sessions, path: checkout_path, present, }
}

///|
pub impl ToJson for WorktreeInfo with fn to_json(self) {
  let fields : Map[String, Json] = {
    "name": Json(self.name),
    "base": Json(self.base),
    "sessions": Json(self.sessions),
    "path": Json(self.path),
    "present": Json(self.present),
  }
  if self.branch is Some(branch) {
    fields["branch"] = Json(branch)
  }
  Json(fields)
}

///|
#derive(Debug, Eq)
pub(all) struct WorktreesReply {
  worktrees : Array[WorktreeInfo]
}

///|
/// A create's reply names the worktree it made — the client sends no name
/// and needs the generated one to start the bound conversation.
#derive(Debug, Eq)
pub(all) struct WorktreeCreateReply {
  name : String
  worktrees : Array[WorktreeInfo]
}

///|
/// A worktree creation either returns the existing success object or a safe
/// domain refusal. Refusals ride in the reply body because the local Proton
/// boundary deliberately hides arbitrary handler diagnostics.
#derive(Debug, Eq)
pub(all) enum WorktreeCreateResult {
  WorktreeCreatedReply(WorktreeCreateReply)
  WorktreeCreateError(String)
}

///|
pub impl ToJson for WorktreeCreateResult with fn to_json(self) {
  match self {
    WorktreeCreatedReply(reply) => ToJson::to_json(reply)
    WorktreeCreateError(message) => { "error": message }
  }
}

///|
pub impl FromJson for WorktreeCreateResult with fn from_json(json, path) {
  guard json is Object(fields) else {
    raise JsonDecodeError((path, "expected a worktree creation result"))
  }
  match fields.get("error") {
    Some(String(message)) => WorktreeCreateError(message)
    Some(_) =>
      raise JsonDecodeError(
        (path.add_key("error"), "worktree creation error must be a string"),
      )
    None => WorktreeCreatedReply(@json.from_json(json))
  }
}

///|
pub extend ArchiveNeedsForceReply with ToJson::{to_json}

///|
pub extend CheckoutRemoval with ToJson::{to_json}

///|
pub extend WorktreeCreateReply with ToJson::{to_json}

///|
pub extend WorktreeCreateResult with ToJson::{to_json}

///|
pub extend WorktreeInfo with ToJson::{to_json}

///|
pub extend WorktreesReply with ToJson::{to_json}

///|
pub impl FromJson for ArchiveNeedsForceReply with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "ArchiveNeedsForceReply")
  {
    worktree: @json.from_json(
      object.required_json("worktree"),
      path=path.add_key("worktree"),
    ),
    dirty_paths: @json.from_json(
      object.required_json("dirty_paths"),
      path=path.add_key("dirty_paths"),
    ),
    dirty_path_count: @json.from_json(
      object.required_json("dirty_path_count"),
      path=path.add_key("dirty_path_count"),
    ),
  }
}

///|
pub impl ToJson for ArchiveNeedsForceReply with fn to_json(self) {
  {
    "worktree": Json(self.worktree),
    "dirty_paths": Json(self.dirty_paths),
    "dirty_path_count": Json(self.dirty_path_count),
  }
}

///|
pub impl FromJson for WorktreesReply with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "WorktreesReply")
  {
    worktrees: @json.from_json(
      object.required_json("worktrees"),
      path=path.add_key("worktrees"),
    ),
  }
}

///|
pub impl ToJson for WorktreesReply with fn to_json(self) {
  { "worktrees": Json(self.worktrees) }
}

///|
pub impl FromJson for WorktreeCreateReply with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "WorktreeCreateReply")
  {
    name: @json.from_json(
      object.required_json("name"),
      path=path.add_key("name"),
    ),
    worktrees: @json.from_json(
      object.required_json("worktrees"),
      path=path.add_key("worktrees"),
    ),
  }
}

///|
pub impl ToJson for WorktreeCreateReply with fn to_json(self) {
  { "name": Json(self.name), "worktrees": Json(self.worktrees) }
}
