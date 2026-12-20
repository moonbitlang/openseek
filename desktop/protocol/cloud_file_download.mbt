///|
/// The Cloud API origin is shared by browser requests and window-only downloads.
pub const CloudOrigin = "https://cloud.moonbit365.com"

///|
/// Selects which Cloud session file store a file request addresses.
#derive(Eq, Debug)
pub(all) enum CloudFileScope {
  Workspace
  Artifact
}

///|
/// Only complete original bytes belong here, never a rendered preview.
#derive(Eq, Debug)
pub(all) struct CloudFileCache {
  etag : String
  data_base64 : String
}

///|
#derive(Eq, Debug)
pub(all) struct CloudFileDownloadPayload {
  account : String
  session : String
  path : String
  scope : CloudFileScope
  cached : CloudFileCache?
}

///|
/// Saved bytes and revealing them are separate outcomes.
#derive(Eq, Debug)
pub(all) enum CloudFileDownloadReply {
  Saved(path~ : String, revealed~ : Bool)
  Failed(message~ : String)
}

///|
pub impl FromJson for CloudFileCache with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "Cloud file cache")
  {
    etag: object.required_string("etag"),
    data_base64: object.required_string("data_base64"),
  }
}

///|
pub impl ToJson for CloudFileCache with fn to_json(self) {
  { "etag": self.etag, "data_base64": self.data_base64 }
}

///|
pub impl FromJson for CloudFileScope with fn from_json(json, path) {
  match json {
    String("workspace") => Workspace
    String("artifact") => Artifact
    _ => raise JsonDecodeError((path, "unknown Cloud file scope"))
  }
}

///|
pub impl ToJson for CloudFileScope with fn to_json(self) {
  match self {
    Workspace => Json("workspace")
    Artifact => Json("artifact")
  }
}

///|
pub impl FromJson for CloudFileDownloadPayload with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "Cloud file download")
  {
    account: object.required_string("account"),
    session: object.required_string("session"),
    path: object.required_string("path"),
    scope: object
    .optional_json("scope")
    .map(value => @json.from_json(value, path=path.add_key("scope")))
    .unwrap_or(Workspace),
    cached: object
    .optional_json("cached")
    .map(value => @json.from_json(value, path=path.add_key("cached"))),
  }
}

///|
pub impl ToJson for CloudFileDownloadPayload with fn to_json(self) {
  let fields : Map[String, Json] = {
    "account": Json(self.account),
    "session": Json(self.session),
    "path": Json(self.path),
  }
  if self.scope is Artifact {
    fields["scope"] = self.scope.to_json()
  }
  if self.cached is Some(cached) {
    fields["cached"] = cached.to_json()
  }
  Json(fields)
}

///|
pub impl FromJson for CloudFileDownloadReply with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "Cloud file download reply")
  match object.required_string("kind") {
    "saved" =>
      Saved(
        path=object.required_string("path"),
        revealed=object.required_bool("revealed"),
      )
    "failed" => Failed(message=object.required_string("message"))
    _ =>
      raise JsonDecodeError((path.add_key("kind"), "unknown download outcome"))
  }
}

///|
pub impl ToJson for CloudFileDownloadReply with fn to_json(self) {
  match self {
    Saved(path~, revealed~) =>
      { "kind": "saved", "path": path, "revealed": revealed }
    Failed(message~) => { "kind": "failed", "message": message }
  }
}

///|
pub extend CloudFileScope with ToJson::{to_json}

///|
pub extend CloudFileCache with ToJson::{to_json}

///|
pub extend CloudFileDownloadPayload with ToJson::{to_json}

///|
pub extend CloudFileDownloadReply with ToJson::{to_json}
