///|
type JsonObject = @json_object.JsonObject

///|
/// A tolerant optional read: a wrong-typed value reads as absent instead of
/// refusing the whole payload, which is what the lifecycle readers want — a
/// report must not disappear because one display field is malformed. The
/// `JsonObject` readers deliberately do the opposite and raise, so these
/// two stay separate rather than becoming an option on them.
fn lenient_string(fields : Map[String, Json], name : String) -> String? {
  guard fields.get(name) is Some(String(value)) else { return None }
  Some(value)
}

///|
/// `lenient_string` for a JSON number, truncated the way the raising integer
/// readers truncate.
fn lenient_int(fields : Map[String, Json], name : String) -> Int32? {
  guard fields.get(name) is Some(Number(value, ..)) else { return None }
  Some(value.to_int())
}
