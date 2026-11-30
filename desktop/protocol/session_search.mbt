// Title and message-body search across the host’s registered session stores.

///|
#derive(Debug, Eq)
pub(all) enum SessionSearchRole {
  User
  Assistant
}

///|
pub impl FromJson for SessionSearchRole with fn from_json(json, path) {
  match json {
    String("user") => User
    String("assistant") => Assistant
    _ => raise JsonDecodeError((path, "expected \"user\" or \"assistant\""))
  }
}

///|
pub impl ToJson for SessionSearchRole with fn to_json(self) {
  match self {
    User => Json("user")
    Assistant => Json("assistant")
  }
}

///|
pub extend SessionSearchRole with Debug::{to_repr}

///|
pub extend SessionSearchRole with Eq::{equal, not_equal}

///|
pub extend SessionSearchRole with FromJson::{from_json}

///|
pub extend SessionSearchRole with ToJson::{to_json}

///|
#derive(Debug, Eq)
pub(all) struct SessionSearchExcerpt {
  text : String
  role : SessionSearchRole
  match_start : Int32
  match_end : Int32
}

///|
pub impl FromJson for SessionSearchExcerpt with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "session search excerpt")
  {
    text: object.required_string("text"),
    role: @json.from_json(
      object.required_json("role"),
      path=path.add_key("role"),
    ),
    match_start: object.required_int("match_start"),
    match_end: object.required_int("match_end"),
  }
}

///|
pub impl ToJson for SessionSearchExcerpt with fn to_json(self) {
  Json({
    "text": ToJson::to_json(self.text),
    "role": ToJson::to_json(self.role),
    "match_start": ToJson::to_json(self.match_start),
    "match_end": ToJson::to_json(self.match_end),
  })
}

///|
pub extend SessionSearchExcerpt with Debug::{to_repr}

///|
pub extend SessionSearchExcerpt with Eq::{equal, not_equal}

///|
pub extend SessionSearchExcerpt with FromJson::{from_json}

///|
pub extend SessionSearchExcerpt with ToJson::{to_json}

///|
#derive(Debug, Eq)
pub(all) struct SessionSearchError {
  code : String
  message : String
}

///|
pub impl FromJson for SessionSearchError with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "session search error")
  {
    code: object.required_string("code"),
    message: object.required_string("message"),
  }
}

///|
pub impl ToJson for SessionSearchError with fn to_json(self) {
  Json({
    "code": ToJson::to_json(self.code),
    "message": ToJson::to_json(self.message),
  })
}

///|
pub extend SessionSearchError with Debug::{to_repr}

///|
pub extend SessionSearchError with Eq::{equal, not_equal}

///|
pub extend SessionSearchError with FromJson::{from_json}

///|
pub extend SessionSearchError with ToJson::{to_json}

///|
#derive(Debug, Eq)
pub(all) struct SessionSearchPayload {
  query : String
  include_archived : Bool
  generation : Int32?
  limit : Int32?
  include_titles : Bool?
}

///|
pub impl FromJson for SessionSearchPayload with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "session search")
  {
    query: object.required_string("query"),
    include_archived: object.required_bool("include_archived"),
    generation: object.optional_int("generation"),
    limit: object.optional_int("limit"),
    include_titles: object.optional_bool("include_titles"),
  }
}

///|
pub impl ToJson for SessionSearchPayload with fn to_json(self) {
  let fields : Map[String, Json] = {
    "query": ToJson::to_json(self.query),
    "include_archived": ToJson::to_json(self.include_archived),
  }
  if self.generation is Some(value) {
    fields["generation"] = ToJson::to_json(value)
  }
  if self.limit is Some(value) {
    fields["limit"] = ToJson::to_json(value)
  }
  if self.include_titles is Some(value) {
    fields["include_titles"] = ToJson::to_json(value)
  }
  Json(fields)
}

///|
pub extend SessionSearchPayload with Debug::{to_repr}

///|
pub extend SessionSearchPayload with Eq::{equal, not_equal}

///|
pub extend SessionSearchPayload with FromJson::{from_json}

///|
pub extend SessionSearchPayload with ToJson::{to_json}

///|
#derive(Debug, Eq)
pub(all) struct CancelSessionSearchPayload {
  generation : Int32
}

///|
pub impl FromJson for CancelSessionSearchPayload with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "cancel session search")
  { generation: object.required_int("generation"), }
}

///|
pub impl ToJson for CancelSessionSearchPayload with fn to_json(self) {
  Json({ "generation": ToJson::to_json(self.generation) })
}

///|
pub extend CancelSessionSearchPayload with Debug::{to_repr}

///|
pub extend CancelSessionSearchPayload with Eq::{equal, not_equal}

///|
pub extend CancelSessionSearchPayload with FromJson::{from_json}

///|
pub extend CancelSessionSearchPayload with ToJson::{to_json}

///|
#derive(Debug, Eq)
pub(all) struct SessionSearchHit {
  session : String
  workspace : String
  title : String
  archived : Bool
  updated_at_ms : Double?
  title_matched : Bool
  excerpt : SessionSearchExcerpt?
}

///|
pub impl FromJson for SessionSearchHit with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "session search")
  {
    session: object.required_string("session"),
    workspace: object.required_string("workspace"),
    title: object.required_string("title"),
    archived: object.required_bool("archived"),
    updated_at_ms: object
    .optional_json("updated_at_ms")
    .map(value => @json.from_json(value, path=path.add_key("updated_at_ms"))),
    title_matched: object.optional_bool("title_matched").unwrap_or(true),
    excerpt: object
    .optional_json("excerpt")
    .map(value => @json.from_json(value, path=path.add_key("excerpt"))),
  }
}

///|
pub impl ToJson for SessionSearchHit with fn to_json(self) {
  let fields : Map[String, Json] = {
    "session": ToJson::to_json(self.session),
    "workspace": ToJson::to_json(self.workspace),
    "title": ToJson::to_json(self.title),
    "archived": ToJson::to_json(self.archived),
    "title_matched": ToJson::to_json(self.title_matched),
  }
  if self.updated_at_ms is Some(value) {
    fields["updated_at_ms"] = Json(value)
  }
  if self.excerpt is Some(value) {
    fields["excerpt"] = ToJson::to_json(value)
  }
  Json(fields)
}

///|
pub extend SessionSearchHit with Debug::{to_repr}

///|
pub extend SessionSearchHit with Eq::{equal, not_equal}

///|
pub extend SessionSearchHit with FromJson::{from_json}

///|
pub extend SessionSearchHit with ToJson::{to_json}

///|
#derive(Debug, Eq)
pub(all) struct SessionSearchReply {
  hits : Array[SessionSearchHit]
  errors : Array[String]
  has_more : Bool
  generation : Int32
  cancelled : Bool
  body_error : SessionSearchError?
}

///|
pub impl FromJson for SessionSearchReply with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "session search")
  {
    hits: @json.from_json(
      object.required_json("hits"),
      path=path.add_key("hits"),
    ),
    errors: @json.from_json(
      object.required_json("errors"),
      path=path.add_key("errors"),
    ),
    has_more: object.required_bool("has_more"),
    generation: object.optional_int("generation").unwrap_or(0),
    cancelled: object.optional_bool("cancelled").unwrap_or(false),
    body_error: object
    .optional_json("body_error")
    .map(value => @json.from_json(value, path=path.add_key("body_error"))),
  }
}

///|
pub impl ToJson for SessionSearchReply with fn to_json(self) {
  let fields : Map[String, Json] = {
    "hits": ToJson::to_json(self.hits),
    "errors": ToJson::to_json(self.errors),
    "has_more": ToJson::to_json(self.has_more),
    "generation": ToJson::to_json(self.generation),
    "cancelled": ToJson::to_json(self.cancelled),
  }
  if self.body_error is Some(value) {
    fields["body_error"] = ToJson::to_json(value)
  }
  Json(fields)
}

///|
pub extend SessionSearchReply with Debug::{to_repr}

///|
pub extend SessionSearchReply with Eq::{equal, not_equal}

///|
pub extend SessionSearchReply with FromJson::{from_json}

///|
pub extend SessionSearchReply with ToJson::{to_json}
