///|
/// Stable account identity; login and avatar are display metadata.
#derive(Eq)
pub(all) struct AccountUser {
  user_id : String
  login : String
  avatar_url : String
}

///|
/// The current client's account credential, never part of host broadcasts.
#derive(Eq)
pub(all) struct AccountSession {
  token : String
  user : AccountUser
}

///|
#derive(Eq)
pub(all) struct RemoteAccessPayload {
  enabled : Bool
}

///|
/// Identifies the exact signed-in account to delete, preventing a race across
/// an account switch.
#derive(Debug, Eq)
pub(all) struct AccountDeletePayload {
  expected_user_id : String
}

///|
/// RPC reply for `auth.delete_account` and HTTP outcome of
/// `DELETE /v2/auth/account`. Only `Deleting` and `Unauthorized` clear local
/// credentials; any local cleanup failure rides separately so terminal
/// outcomes are never downgraded to retryable failures.
#derive(Debug, Eq)
pub(all) enum AccountDeleteReply {
  Deleting(cleanup_error~ : String?)
  ReauthenticationRequired
  Busy(retry_after_seconds~ : Int32?)
  Unavailable
  Unauthorized(cleanup_error~ : String?)
  TimedOut
  Failed(String)
}

///|
pub impl FromJson for AccountUser with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "account user")
  let user_id = object.required_string("user_id")
  let login = object.required_string("login")
  guard !user_id.is_blank() && !login.is_blank() else {
    raise JsonDecodeError((path, "account identity must not be blank"))
  }
  { user_id, login, avatar_url: object.required_string("avatar_url"), }
}

///|
pub impl ToJson for AccountUser with fn to_json(self) {
  {
    "user_id": self.user_id,
    "login": self.login,
    "avatar_url": self.avatar_url,
  }
}

///|
pub impl FromJson for AccountSession with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "account session")
  let token = object.required_string("token")
  guard token.has_prefix("ts_") && token.length() > 3 else {
    raise JsonDecodeError((path.add_key("token"), "expected account token"))
  }
  {
    token,
    user: @json.from_json(
      object.required_json("user"),
      path=path.add_key("user"),
    ),
  }
}

///|
pub impl ToJson for AccountSession with fn to_json(self) {
  { "token": self.token, "user": self.user.to_json() }
}

///|
pub impl FromJson for AccountSessionReply with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "account session reply")
  {
    session: object
    .optional_json("session")
    .map(value => @json.from_json(value, path=path.add_key("session"))),
  }
}

///|
pub impl ToJson for AccountSessionReply with fn to_json(self) {
  match self.session {
    Some(session) => { "session": session.to_json() }
    None => {
      let fields : Map[String, Json] = Map([])
      Json(fields)
    }
  }
}

///|
pub impl FromJson for RemoteAccessPayload with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "remote access payload")
  {
    enabled: @json.from_json(
      object.required_json("enabled"),
      path=path.add_key("enabled"),
    ),
  }
}

///|
pub impl ToJson for RemoteAccessPayload with fn to_json(self) {
  { "enabled": self.enabled }
}

///|
pub extend AccountUser with ToJson::{to_json}

///|
pub extend AccountSession with ToJson::{to_json}

///|
pub extend AccountSessionReply with ToJson::{to_json}

///|
pub extend RemoteAccessPayload with ToJson::{to_json}

///|
pub impl FromJson for AccountDeletePayload with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "account delete payload")
  let expected_user_id = object.required_string("expected_user_id")
  guard !expected_user_id.is_blank() else {
    raise JsonDecodeError(
      (path.add_key("expected_user_id"), "expected non-blank user_id"),
    )
  }
  { expected_user_id, }
}

///|
pub impl ToJson for AccountDeletePayload with fn to_json(self) {
  { "expected_user_id": self.expected_user_id }
}

///|
pub impl FromJson for AccountDeleteReply with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "account delete reply")
  fn optional_cleanup_error() -> String? raise @json.JsonDecodeError {
    match object.optional_json("cleanup_error") {
      Some(value) =>
        Some(@json.from_json(value, path=path.add_key("cleanup_error")))
      None => None
    }
  }
  match object.required_string("status") {
    "deleting" => Deleting(cleanup_error=optional_cleanup_error())
    "reauthentication_required" => ReauthenticationRequired
    "busy" => {
      let retry_after_seconds : Int32? = match
        object.optional_json("retry_after_seconds") {
        Some(value) =>
          Some(@json.from_json(value, path=path.add_key("retry_after_seconds")))
        None => None
      }
      Busy(retry_after_seconds~)
    }
    "unavailable" => Unavailable
    "unauthorized" => Unauthorized(cleanup_error=optional_cleanup_error())
    "timed_out" => TimedOut
    "failed" => Failed(object.required_string("error"))
    _ =>
      raise JsonDecodeError(
        (path.add_key("status"), "unknown account delete status"),
      )
  }
}

///|
pub impl ToJson for AccountDeleteReply with fn to_json(self) {
  match self {
    Deleting(cleanup_error~) => {
      let fields : Map[String, Json] = { "status": "deleting" }
      if cleanup_error is Some(message) {
        fields["cleanup_error"] = Json(message)
      }
      Json::object(fields)
    }
    ReauthenticationRequired => { "status": "reauthentication_required" }
    Busy(retry_after_seconds~) => {
      let fields : Map[String, Json] = { "status": "busy" }
      if retry_after_seconds is Some(seconds) {
        fields["retry_after_seconds"] = Json(seconds)
      }
      Json::object(fields)
    }
    Unavailable => { "status": "unavailable" }
    Unauthorized(cleanup_error~) => {
      let fields : Map[String, Json] = { "status": "unauthorized" }
      if cleanup_error is Some(message) {
        fields["cleanup_error"] = Json(message)
      }
      Json::object(fields)
    }
    TimedOut => { "status": "timed_out" }
    Failed(message) => { "status": "failed", "error": message }
  }
}

///|
/// Immutable standalone files captured together before sharing or downloading.
#derive(Eq)
pub(all) struct SessionSnapshot {
  html : String
  json : String
}

///|
pub impl FromJson for SessionSnapshot with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "session snapshot")
  {
    html: object.required_string("html"),
    json: object.required_string("json"),
  }
}

///|
pub impl ToJson for SessionSnapshot with fn to_json(self) {
  { "html": self.html, "json": self.json }
}

///|
pub extend SessionSnapshot with ToJson::{to_json}

///|
/// Window-only save request. The destination is always selected by the user.
#derive(Eq)
pub(all) struct SnapshotSavePayload {
  session : String
  html : String
}

///|
pub impl FromJson for SnapshotSavePayload with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "snapshot save payload")
  {
    session: object.required_string("session"),
    html: object.required_string("html"),
  }
}

///|
pub impl ToJson for SnapshotSavePayload with fn to_json(self) {
  { "session": self.session, "html": self.html }
}

///|
pub extend SnapshotSavePayload with ToJson::{to_json}
