///|
/// A decoded JSON object plus the path it was found at, so every field error
/// can name its exact location. Readers deliberately ignore unknown fields for
/// forward evolution; each concrete codec still names every field it consumes
/// and decides how `null` differs from absence.
pub struct JsonObject {
  fields : Map[String, Json]
  path : @json.JsonPath
}

///|
/// Require `json` to be an object. `expected` names the payload in the failure
/// message, e.g. "Git history payload" reads as "expected Git history payload
/// object".
pub fn JsonObject::decode(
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
pub fn JsonObject::of(
  fields : Map[String, Json],
  path : @json.JsonPath,
) -> JsonObject {
  { fields, path, }
}

///|
pub fn JsonObject::required_json(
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
pub fn JsonObject::optional_json(self : JsonObject, name : String) -> Json? {
  match self.fields.get(name) {
    Some(Null) | None => None
    Some(value) => Some(value)
  }
}

///|
pub fn JsonObject::required_string(
  self : JsonObject,
  name : String,
) -> String raise @json.JsonDecodeError {
  guard self.required_json(name) is String(value) else {
    raise JsonDecodeError((self.path.add_key(name), "expected string"))
  }
  value
}

///|
pub fn JsonObject::optional_string(
  self : JsonObject,
  name : String,
) -> String? raise @json.JsonDecodeError {
  guard self.optional_json(name) is Some(value) else { return None }
  guard value is String(value) else {
    raise JsonDecodeError((self.path.add_key(name), "expected string or null"))
  }
  Some(value)
}

///|
pub fn JsonObject::required_bool(
  self : JsonObject,
  name : String,
) -> Bool raise @json.JsonDecodeError {
  match self.required_json(name) {
    True => true
    False => false
    _ => raise JsonDecodeError((self.path.add_key(name), "expected boolean"))
  }
}

///|
pub fn JsonObject::optional_bool(
  self : JsonObject,
  name : String,
) -> Bool? raise @json.JsonDecodeError {
  guard self.optional_json(name) is Some(value) else { return None }
  match value {
    True => Some(true)
    False => Some(false)
    _ =>
      raise JsonDecodeError(
        (self.path.add_key(name), "expected boolean or null"),
      )
  }
}

///|
pub fn JsonObject::required_int(
  self : JsonObject,
  name : String,
) -> Int32 raise @json.JsonDecodeError {
  @json.from_json(self.required_json(name), path=self.path.add_key(name))
}

///|
pub fn JsonObject::optional_int(
  self : JsonObject,
  name : String,
) -> Int32? raise @json.JsonDecodeError {
  guard self.optional_json(name) is Some(value) else { return None }
  Some(@json.from_json(value, path=self.path.add_key(name)))
}

///|
pub fn JsonObject::required_array(
  self : JsonObject,
  name : String,
) -> Array[Json] raise @json.JsonDecodeError {
  guard self.required_json(name) is Array(values) else {
    raise JsonDecodeError((self.path.add_key(name), "expected array"))
  }
  values
}

///|
/// Decode every element of the array at `name`, naming the failing index in
/// the path — what every list-bearing Desktop reply used to spell out with its
/// own indexed loop.
pub fn[T : @json.FromJson] JsonObject::required_array_of(
  self : JsonObject,
  name : String,
) -> Array[T] raise @json.JsonDecodeError {
  let at = self.path.add_key(name)
  [
    for index, raw in self.required_array(name) => {
      @json.from_json(raw, path=at.add_index(index))
    }
  ]
}

///|
pub fn JsonObject::required_string_array(
  self : JsonObject,
  name : String,
) -> Array[String] raise @json.JsonDecodeError {
  let decoded : Array[String] = []
  for index, raw in self.required_array(name) {
    guard raw is String(value) else {
      raise JsonDecodeError(
        (self.path.add_key(name).add_index(index), "expected string"),
      )
    }
    decoded.push(value)
  }
  decoded
}
