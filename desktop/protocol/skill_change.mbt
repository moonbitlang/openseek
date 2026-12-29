///|
#derive(Eq, Debug)
pub(all) enum SkillChange {
  Upsert(SkillListing)
  Removed(String)
  EnabledChanged(id~ : String, enabled~ : Bool)
}

///|
pub impl ToJson for SkillChange with fn to_json(self) {
  match self {
    Upsert(item) => { "kind": "upsert", "item": item.to_json() }
    Removed(id) => { "kind": "removed", "id": id }
    EnabledChanged(id~, enabled~) =>
      { "kind": "enabled", "id": id, "enabled": enabled }
  }
}

///|
pub impl FromJson for SkillChange with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "SkillChange")
  match (object.required_string("kind"), object.fields.length()) {
    ("upsert", 2) =>
      Upsert(
        @json.from_json(object.required_json("item"), path=path.add_key("item")),
      )
    ("removed", 2) => Removed(object.required_string("id"))
    ("enabled", 3) =>
      EnabledChanged(
        id=object.required_string("id"),
        enabled=object.required_bool("enabled"),
      )
    _ => raise JsonDecodeError((path, "invalid skill change kind or fields"))
  }
}
