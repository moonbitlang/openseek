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
fn JsonObject::decode(
  json : Json,
  path : @json.JsonPath,
  message : String,
) -> JsonObject raise @json.JsonDecodeError {
  guard json is Object(fields) else { raise JsonDecodeError((path, message)) }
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
fn[T : FromJson] JsonObject::optional(
  self : JsonObject,
  name : String,
) -> T? raise @json.JsonDecodeError {
  match self.fields.get(name) {
    Some(Null) | None => None
    Some(value) => Some(@json.from_json(value, path=self.path.add_key(name)))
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
fn[T : FromJson] JsonObject::required(
  self : JsonObject,
  name : String,
) -> T raise @json.JsonDecodeError {
  @json.from_json(self.required_json(name), path=self.path.add_key(name))
}
