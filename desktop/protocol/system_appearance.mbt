///|
pub impl FromJson for AppSystemAppearanceReply with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "system appearance reply")
  { dark: object.required_bool("dark"), }
}

///|
pub impl ToJson for AppSystemAppearanceReply with fn to_json(self) {
  { "dark": Json(self.dark) }
}

///|
pub extend AppSystemAppearanceReply with ToJson::{to_json}
