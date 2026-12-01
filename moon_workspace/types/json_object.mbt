///|
/// A decoded JSON object plus the path it was found at, so every field error
/// can name its exact location. Readers deliberately ignore unknown fields for
/// forward evolution; each concrete codec still names every field it consumes
/// and decides how `null` differs from absence.
priv struct JsonObject {
  fields : Map[String, Json]
  path : @json.JsonPath
}

///|
/// Require `json` to be an object. `expected` names the payload in the failure
/// message, e.g. "Git history payload" reads as "expected Git history payload
/// object".
fn JsonObject::decode(
  json : Json,
  path : @json.JsonPath,
  expected : String,
) -> JsonObject raise @json.JsonDecodeError {
  guard json is Object(fields) else {
    raise JsonDecodeError((path, "expected \{expected} object"))
  }
  { fields, path, }
}

///|
/// A reader over fields the caller has already destructured. The message and
/// reply payloads phrase their own top-level failure — "expected worktree
/// creation payload", not "expected worktree creation object" — so they guard
/// first and read fields through this.
fn JsonObject::of(
  fields : Map[String, Json],
  path : @json.JsonPath,
) -> JsonObject {
  { fields, path, }
}

///|
fn JsonObject::required_json(
  self : JsonObject,
  name : String,
) -> Json raise @json.JsonDecodeError {
  match self.fields.get(name) {
    Some(value) => value
    None =>
      raise JsonDecodeError((self.path.add_key(name), "missing required field"))
  }
}

///|
/// The value at `name`, treating an explicit `null` the same as absence.
fn JsonObject::optional_json(self : JsonObject, name : String) -> Json? {
  match self.fields.get(name) {
    Some(Null) | None => None
    Some(value) => Some(value)
  }
}

///|
fn JsonObject::required_string(
  self : JsonObject,
  name : String,
) -> String raise @json.JsonDecodeError {
  guard self.required_json(name) is String(value) else {
    raise JsonDecodeError((self.path.add_key(name), "expected string"))
  }
  value
}

///|
fn JsonObject::required_int(
  self : JsonObject,
  name : String,
) -> Int32 raise @json.JsonDecodeError {
  @json.from_json(self.required_json(name), path=self.path.add_key(name))
}
