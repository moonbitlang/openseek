///|
/// Window-local Proton `WebContentsHandle::find_in_page` request.
#derive(Debug, Eq)
pub(all) struct AppFindInPagePayload {
  query : String
  forward : Bool
  find_next : Bool
}

///|
pub impl ToJson for AppFindInPagePayload with fn to_json(self) {
  {
    "query": Json(self.query),
    "forward": Json(self.forward),
    "find_next": Json(self.find_next),
  }
}

///|
pub impl FromJson for AppFindInPagePayload with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "AppFindInPagePayload")
  {
    query: object.required_string("query"),
    forward: object.required_bool("forward"),
    find_next: object.required_bool("find_next"),
  }
}

///|
pub extend AppFindInPagePayload with ToJson::{to_json}

///|
#derive(Debug, Eq)
pub(all) struct AppFindInPageReply {
  request_id : Int32
}

///|
pub impl ToJson for AppFindInPageReply with fn to_json(self) {
  { "request_id": Json(self.request_id) }
}

///|
pub impl FromJson for AppFindInPageReply with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "AppFindInPageReply")
  { request_id: object.required_int("request_id"), }
}

///|
pub extend AppFindInPageReply with ToJson::{to_json}

///|
#derive(Debug, Eq)
pub(all) struct AppStopFindInPagePayload {
  clear_selection : Bool
}

///|
pub impl ToJson for AppStopFindInPagePayload with fn to_json(self) {
  { "clear_selection": Json(self.clear_selection) }
}

///|
pub impl FromJson for AppStopFindInPagePayload with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "AppStopFindInPagePayload")
  { clear_selection: object.required_bool("clear_selection"), }
}

///|
pub extend AppStopFindInPagePayload with ToJson::{to_json}

///|
/// Window-local `WebContentsEvent::FoundInPage` progress/final report.
#derive(Debug, Eq)
pub(all) struct AppFoundInPagePayload {
  request_id : Int32
  active_match_ordinal : Int32
  matches : Int32
  final_update : Bool
}

///|
pub impl ToJson for AppFoundInPagePayload with fn to_json(self) {
  {
    "request_id": Json(self.request_id),
    "active_match_ordinal": Json(self.active_match_ordinal),
    "matches": Json(self.matches),
    "final_update": Json(self.final_update),
  }
}

///|
pub impl FromJson for AppFoundInPagePayload with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "AppFoundInPagePayload")
  {
    request_id: object.required_int("request_id"),
    active_match_ordinal: object.required_int("active_match_ordinal"),
    matches: object.required_int("matches"),
    final_update: object.required_bool("final_update"),
  }
}

///|
pub extend AppFoundInPagePayload with ToJson::{to_json}
