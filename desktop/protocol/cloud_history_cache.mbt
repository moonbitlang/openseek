///|
#derive(Eq)
pub(all) enum CloudHistoryView {
  Minimal
  Detail
}

///|
pub fn CloudHistoryView::wire_name(self : CloudHistoryView) -> String {
  match self {
    Minimal => "minimal"
    Detail => "detail"
  }
}

///|
fn JsonObject::history_view(
  self : JsonObject,
) -> CloudHistoryView raise @json.JsonDecodeError {
  match self.optional_string("view") {
    None | Some("detail") => Detail
    Some("minimal") => Minimal
    _ =>
      raise JsonDecodeError(
        (self.path.add_key("view"), "unknown Cloud history view"),
      )
  }
}

///|
/// The persisted part of a Cloud history page and its saved prediction.
/// Live status is derived from current observations.
pub(all) struct CloudHistoryCachePage {
  session : SessionDocument
  messages : Array[Json]
  prediction : @wire.PredictionRecord?
  offset : Int32?
  etag : String?
}

///|
#derive(Eq)
pub(all) enum CloudHistoryLocation {
  Independent
  // Legacy catalogs recorded project membership without checkout identity.
  Project(String, String)
  ProjectRoot(String, String)
  Worktree(String, String, String)
}

///|
/// Retain the original string and tagged array encodings in existing caches.
pub impl ToJson for CloudHistoryLocation with fn to_json(self) {
  match self {
    Independent => "Independent"
    Project(id, name) => ["Project", Json(id), Json(name)]
    ProjectRoot(id, name) => ["ProjectRoot", Json(id), Json(name)]
    Worktree(id, name, tree) => ["Worktree", Json(id), Json(name), Json(tree)]
  }
}

///|
pub impl FromJson for CloudHistoryLocation with fn from_json(json, path) {
  match json {
    String("Independent") => Independent
    Array([String("Project"), String(id), String(name)]) => Project(id, name)
    Array([String("ProjectRoot"), String(id), String(name)]) if !id.is_empty() =>
      ProjectRoot(id, name)
    Array([String("Worktree"), String(id), String(name), String(tree)]) if !id.is_empty() &&
      !tree.is_empty() => Worktree(id, name, tree)
    _ => raise JsonDecodeError((path, "invalid Cloud history location"))
  }
}

///|
pub(all) enum CloudHistoryCacheAction {
  List
  SaveTitles(
    Map[String, String],
    locations~ : Map[String, CloudHistoryLocation],
  )
  Read(session~ : String, view~ : CloudHistoryView)
  Write(
    session~ : String,
    view~ : CloudHistoryView,
    page~ : CloudHistoryCachePage,
  )
  Remove(session~ : String)
}

///|
pub(all) struct CloudHistoryCacheRequest {
  token : String
  action : CloudHistoryCacheAction
}

///|
pub(all) struct CloudHistoryCacheEntry {
  session : String
  title : String?
  // Older catalogs have titles but no reliable project membership.
  location : CloudHistoryLocation?
}

///|
pub(all) enum CloudHistoryCacheReply {
  Done
  Page(CloudHistoryCachePage?)
  Entries(Array[CloudHistoryCacheEntry])
}

///|
pub impl FromJson for CloudHistoryCachePage with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "Cloud history cache page")
  let etag = object.optional_string("etag")
  // Legacy pages lack this field. Restore their transcript but fetch the
  // response body to recover any prediction covered by the old validator.
  let (prediction, etag) = match object.fields.get("prediction") {
    Some(Null) => (None, etag)
    Some(value) =>
      (Some(@json.from_json(value, path=path.add_key("prediction"))), etag) catch {
        _ => (None, None)
      }
    None => (None, None)
  }
  {
    session: @json.from_json(
      object.required_json("session"),
      path=path.add_key("session"),
    ),
    messages: @json.from_json(
      object.required_json("messages"),
      path=path.add_key("messages"),
    ),
    prediction,
    offset: object.optional_int("offset"),
    etag,
  }
}

///|
pub impl ToJson for CloudHistoryCachePage with fn to_json(self) {
  {
    "session": self.session.to_json(),
    "messages": Json(self.messages),
    "prediction": self.prediction.map_or(Json::null(), value => value.to_json()),
    "offset": self.offset.map_or(Json::null(), value => Json(value)),
    "etag": self.etag.map_or(Json::null(), value => Json(value)),
  }
}

///|
pub impl FromJson for CloudHistoryCacheRequest with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "Cloud history cache request")
  let action = match object.required_string("action") {
    "save_titles" =>
      SaveTitles(
        @json.from_json(
          object.required_json("titles"),
          path=path.add_key("titles"),
        ),
        locations=@json.from_json(
          object.required_json("locations"),
          path=path.add_key("locations"),
        ),
      )
    "list" => List
    "read" =>
      Read(
        session=object.required_string("session"),
        view=object.history_view(),
      )
    "write" =>
      Write(
        session=object.required_string("session"),
        view=object.history_view(),
        page=@json.from_json(
          object.required_json("page"),
          path=path.add_key("page"),
        ),
      )
    "remove" => Remove(session=object.required_string("session"))
    _ =>
      raise JsonDecodeError((path.add_key("action"), "unknown cache operation"))
  }
  { token: object.required_string("token"), action, }
}

///|
pub impl ToJson for CloudHistoryCacheRequest with fn to_json(self) {
  let fields : Map[String, Json] = { "token": Json(self.token) }
  match self.action {
    SaveTitles(titles, locations~) => {
      fields["action"] = Json("save_titles")
      fields["titles"] = Json(titles)
      fields["locations"] = Json(locations)
    }
    List => fields["action"] = Json("list")
    Read(session~, view~) => {
      fields["view"] = Json(view.wire_name())
      fields["action"] = Json("read")
      fields["session"] = Json(session)
    }
    Write(session~, view~, page~) => {
      fields["view"] = Json(view.wire_name())
      fields["action"] = Json("write")
      fields["session"] = Json(session)
      fields["page"] = Json(page)
    }
    Remove(session~) => {
      fields["action"] = Json("remove")
      fields["session"] = Json(session)
    }
  }
  Json(fields)
}

///|
pub impl FromJson for CloudHistoryCacheEntry with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "Cloud history cache entry")
  {
    session: object.required_string("session"),
    title: object.optional_string("title"),
    location: object
    .optional_json("location")
    .map(value => @json.from_json(value, path=path.add_key("location"))),
  }
}

///|
pub impl ToJson for CloudHistoryCacheEntry with fn to_json(self) {
  {
    "session": self.session,
    "title": self.title.map_or(Json::null(), value => Json(value)),
    "location": self.location.map_or(Json::null(), value => Json(value)),
  }
}

///|
pub impl FromJson for CloudHistoryCacheReply with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "Cloud history cache reply")
  match object.required_string("kind") {
    "done" => Done
    "page" =>
      Page(
        object
        .optional_json("page")
        .map(value => @json.from_json(value, path=path.add_key("page"))),
      )
    "entries" =>
      Entries(
        @json.from_json(
          object.required_json("entries"),
          path=path.add_key("entries"),
        ),
      )
    _ => raise JsonDecodeError((path.add_key("kind"), "unknown cache reply"))
  }
}

///|
pub impl ToJson for CloudHistoryCacheReply with fn to_json(self) {
  match self {
    Done => { "kind": "done" }
    Page(page) =>
      {
        "kind": "page",
        "page": page.map_or(Json::null(), value => value.to_json()),
      }
    Entries(entries) => { "kind": "entries", "entries": Json(entries) }
  }
}

///|
pub extend CloudHistoryCachePage with ToJson::{to_json}

///|
pub extend CloudHistoryCacheRequest with ToJson::{to_json}

///|
pub extend CloudHistoryCacheEntry with ToJson::{to_json}

///|
pub extend CloudHistoryCacheReply with ToJson::{to_json}
