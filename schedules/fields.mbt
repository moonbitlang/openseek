///|
priv struct Fields {
  fields : Map[String, Json]
  path : @json.JsonPath
}

///|
fn Fields::decode(
  json : Json,
  path : @json.JsonPath,
  name : String,
) -> Fields raise @json.JsonDecodeError {
  guard json is Object(fields) else {
    raise JsonDecodeError((path, "expected \{name} object"))
  }
  { fields, path, }
}

///|
fn[T : FromJson] Fields::required(
  self : Fields,
  key : String,
) -> T raise @json.JsonDecodeError {
  let path = self.path.add_key(key)
  guard self.fields.get(key) is Some(value) else {
    raise JsonDecodeError((path, "missing required field"))
  }
  T::from_json(value, path)
}

///|
fn[T : FromJson] Fields::optional(
  self : Fields,
  key : String,
) -> T? raise @json.JsonDecodeError {
  match self.fields.get(key) {
    None | Some(Null) => None
    Some(value) => Some(T::from_json(value, self.path.add_key(key)))
  }
}

///|
fn Fields::timestamp(
  self : Fields,
  key : String,
) -> Int64 raise @json.JsonDecodeError {
  let value : Json = self.required(key)
  guard value is Number(n, ..) &&
    n >= 0 &&
    n <= 9007199254740991.0 &&
    n.to_int64().to_double() == n else {
    raise JsonDecodeError(
      (self.path.add_key(key), "expected exact nonnegative integer"),
    )
  }
  n.to_int64()
}

///|
fn Fields::optional_timestamp(
  self : Fields,
  key : String,
) -> Int64? raise @json.JsonDecodeError {
  match self.fields.get(key) {
    None | Some(Null) => None
    Some(_) => Some(self.timestamp(key))
  }
}

///|
impl FromJson for Fields with fn from_json(json, path) {
  Fields::decode(json, path, "schedule request")
}
