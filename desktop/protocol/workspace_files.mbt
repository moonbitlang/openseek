///|
pub const MaxOfficeFileBytes : Int32 = 20 * 1024 * 1024

///|
/// Replace an exact revision, or create only if absent with an explicit null.
pub(all) struct WorkspaceChange {
  path : String
  expected_sig : String?
  data_base64 : String
}

///|
/// Unlike an omitted field, null is a precondition the server can enforce.
pub impl ToJson for WorkspaceChange with fn to_json(self) {
  {
    "path": Json(self.path),
    "expected_sig": match self.expected_sig {
      None => Json::null()
      Some(sig) => Json(sig)
    },
    "data_base64": Json(self.data_base64),
  }
}

///|
pub impl FromJson for WorkspaceChange with fn from_json(json, path) {
  let obj = JsonObject::decode(json, path, "WorkspaceChange")
  {
    path: obj.required_string("path"),
    expected_sig: match obj.required_json("expected_sig") {
      Null => None
      _ => Some(obj.required_string("expected_sig"))
    },
    data_base64: obj.required_string("data_base64"),
  }
}
