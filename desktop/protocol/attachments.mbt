///|
/// Office packages are ZIP-based and intentionally classified as generic
/// binary by the shared text/image policy. The extension is the host's only
/// format signal here; the viewer performs the structural parse after the
/// bytes arrive in the JS frontend.
pub fn office_media_type(path : String) -> String? {
  let lower = path.to_lower()
  if lower.has_suffix(".docx") {
    Some(
      "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
    )
  } else if lower.has_suffix(".pptx") {
    Some(
      "application/vnd.openxmlformats-officedocument.presentationml.presentation",
    )
  } else if lower.has_suffix(".xlsx") {
    Some("application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")
  } else if lower.has_suffix(".pdf") {
    Some("application/pdf")
  } else {
    None
  }
}

///|
pub using @wire {MaxImageBytes}

///|
/// Browser uploads carry bytes; native selections carry a host-local path.
#derive(Debug, Eq)
pub(all) enum AttachmentSource {
  AttachmentPath(String)
  AttachmentBytes(name~ : String, data_base64~ : String)
}

///|
#derive(Debug, Eq)
pub(all) struct PrepareAttachmentPayload {
  session : String
  workspace : String
  source : AttachmentSource
}

///|
/// Structured refusal cause for `fs.prepare_attachment` and
/// `fs.import_attachment`. Carrying a typed code alongside the fallback
/// message lets the frontend render localized, actionable copy instead of
/// raw English backend errors or `op ext:openseek/<method> failed`.
#derive(Debug, Eq)
pub(all) enum AttachmentRefusal {
  WorkspaceUnavailable
  NotAFile
  NotFound
  AccessDenied
  EmptyFile
  FileTooLarge
  InvalidFileName
  InvalidBytes
  WorkspacePathEscapes
  Other(String)
}

///|
/// Human-readable English fallback message used on the wire and in logs.
pub fn AttachmentRefusal::fallback_message(self : AttachmentRefusal) -> String {
  match self {
    WorkspaceUnavailable => "this conversation has no accessible workspace"
    NotAFile => "attachment must be a file"
    NotFound => "attachment file not found"
    AccessDenied => "permission denied while accessing attachment"
    EmptyFile => "attachment is empty"
    FileTooLarge => "attachments must be 20 MiB or smaller"
    InvalidFileName => "invalid attachment filename"
    InvalidBytes => "invalid attachment bytes"
    WorkspacePathEscapes => "attachment directory escapes the workspace"
    Other(message) => message
  }
}

///|
fn AttachmentRefusal::code(self : AttachmentRefusal) -> String {
  match self {
    WorkspaceUnavailable => "workspace_unavailable"
    NotAFile => "not_a_file"
    NotFound => "not_found"
    AccessDenied => "access_denied"
    EmptyFile => "empty_file"
    FileTooLarge => "file_too_large"
    InvalidFileName => "invalid_filename"
    InvalidBytes => "invalid_bytes"
    WorkspacePathEscapes => "workspace_path_escapes"
    Other(_) => "other"
  }
}

///|
fn AttachmentRefusal::decode(
  object : JsonObject,
  path : @json.JsonPath,
) -> AttachmentRefusal? raise @json.JsonDecodeError {
  guard object.fields.get("error") is Some(error) else { return None }
  guard error is String(message) else {
    raise JsonDecodeError(
      (path.add_key("error"), "attachment error must be a string"),
    )
  }
  let code = object.optional_string("code")
  let refusal = match code {
    Some("workspace_unavailable") => WorkspaceUnavailable
    Some("not_a_file") => NotAFile
    Some("not_found") => NotFound
    Some("access_denied") => AccessDenied
    Some("empty_file") => EmptyFile
    Some("file_too_large") => FileTooLarge
    Some("invalid_filename") => InvalidFileName
    Some("invalid_bytes") => InvalidBytes
    Some("workspace_path_escapes") => WorkspacePathEscapes
    _ => Other(message)
  }
  Some(refusal)
}

///|
fn AttachmentRefusal::encode(self : AttachmentRefusal) -> Json {
  { "code": self.code(), "error": self.fallback_message() }
}

///|
/// Reply to `fs.prepare_attachment`. Command-level refusals travel inside the
/// reply as `{code: "...", error: "..."}` so the local bridge cannot flatten
/// them to the generic `op ext:openseek/fs.prepare_attachment failed`.
#derive(Debug, Eq)
pub(all) enum PrepareAttachmentReply {
  WorkspaceAttachment(path~ : String)
  AttachmentUploadRequired(name~ : String)
  AttachmentImage(name~ : String, url~ : String)
  AttachmentRefused(AttachmentRefusal)
}

///|
/// Reply to `fs.import_attachment`. Success keeps `{path: "..."}`; command-level
/// refusals travel inside the reply as `{code: "...", error: "..."}` so the
/// local bridge cannot flatten them to `op ext:openseek/fs.import_attachment failed`.
#derive(Debug, Eq)
pub(all) enum ImportAttachmentReply {
  ImportedAttachment(path~ : String)
  ImportAttachmentRefused(AttachmentRefusal)
}

///|
#derive(Debug, Eq)
pub(all) struct StageAttachmentsPayload {
  session : String
  workspace : String
  source_root : String
  paths : Array[String]
}

///|
pub impl FromJson for StageAttachmentsPayload with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "attachment staging payload")
  {
    session: object.required_string("session"),
    workspace: object.required_string("workspace"),
    source_root: object.required_string("source_root"),
    paths: object.required_string_array("paths"),
  }
}

///|
pub impl ToJson for StageAttachmentsPayload with fn to_json(self) {
  {
    "session": self.session,
    "workspace": self.workspace,
    "source_root": self.source_root,
    "paths": self.paths,
  }
}

///|
pub extend StageAttachmentsPayload with ToJson::{to_json}

///|
pub impl FromJson for AttachmentSource with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "attachment source")
  match object.required_string("kind") {
    "path" => AttachmentPath(object.required_string("path"))
    "bytes" =>
      AttachmentBytes(
        name=object.required_string("name"),
        data_base64=object.required_string("data_base64"),
      )
    _ =>
      raise JsonDecodeError((path.add_key("kind"), "unknown attachment source"))
  }
}

///|
pub impl ToJson for AttachmentSource with fn to_json(self) {
  match self {
    AttachmentPath(path) => { "kind": "path", "path": path }
    AttachmentBytes(name~, data_base64~) =>
      { "kind": "bytes", "name": name, "data_base64": data_base64 }
  }
}

///|
pub impl FromJson for PrepareAttachmentPayload with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "attachment payload")
  {
    session: object.required_string("session"),
    workspace: object.required_string("workspace"),
    source: @json.from_json(
      object.required_json("source"),
      path=path.add_key("source"),
    ),
  }
}

///|
pub impl ToJson for PrepareAttachmentPayload with fn to_json(self) {
  {
    "session": self.session,
    "workspace": self.workspace,
    "source": self.source,
  }
}

///|
pub impl FromJson for PrepareAttachmentReply with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "attachment preparation reply")
  if AttachmentRefusal::decode(object, path) is Some(refusal) {
    return AttachmentRefused(refusal)
  }
  match object.required_string("kind") {
    "reference" => WorkspaceAttachment(path=object.required_string("path"))
    "upload_required" =>
      AttachmentUploadRequired(name=object.required_string("name"))
    "image" =>
      AttachmentImage(
        name=object.required_string("name"),
        url=object.required_string("url"),
      )
    _ =>
      raise JsonDecodeError(
        (path.add_key("kind"), "unknown attachment preparation reply"),
      )
  }
}

///|
pub impl ToJson for PrepareAttachmentReply with fn to_json(self) {
  match self {
    WorkspaceAttachment(path~) => { "kind": "reference", "path": path }
    AttachmentUploadRequired(name~) =>
      { "kind": "upload_required", "name": name }
    AttachmentImage(name~, url~) =>
      { "kind": "image", "name": name, "url": url }
    AttachmentRefused(refusal) => refusal.encode()
  }
}

///|
pub impl FromJson for ImportAttachmentReply with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "attachment import reply")
  if AttachmentRefusal::decode(object, path) is Some(refusal) {
    return ImportAttachmentRefused(refusal)
  }
  ImportedAttachment(path=object.required_string("path"))
}

///|
pub impl ToJson for ImportAttachmentReply with fn to_json(self) {
  match self {
    ImportedAttachment(path~) => { "path": path }
    ImportAttachmentRefused(refusal) => refusal.encode()
  }
}

///|
pub impl FromJson for PickAttachmentReply with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "attachment picker reply")
  { path: object.optional_string("path"), }
}

///|
pub impl ToJson for PickAttachmentReply with fn to_json(self) {
  let fields : Map[String, Json] = Map([])
  if self.path is Some(path) {
    fields["path"] = Json(path)
  }
  Json::object(fields)
}

///|
pub extend AttachmentSource with ToJson::{to_json}

///|
pub extend PrepareAttachmentPayload with ToJson::{to_json}

///|
pub extend PrepareAttachmentReply with ToJson::{to_json}

///|
pub extend ImportAttachmentReply with ToJson::{to_json}

///|
pub extend PickAttachmentReply with ToJson::{to_json}
