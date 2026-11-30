///|
/// Desktop-only client tools. Credentials stay in the WebSocket owner; the
/// native dispatcher checks the account against the host's signed-in account.
#derive(Debug, Eq)
pub(all) enum CloudMcpRequest {
  Dispatch(account~ : String, session~ : String, message~ : Json)
}

///|
pub fn CloudMcpRequest::account(self : CloudMcpRequest) -> String {
  match self {
    Dispatch(account~, ..) => account
  }
}

///|
pub impl FromJson for CloudMcpRequest with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "Cloud MCP request")
  let account = object.required_string("account")
  match object.required_string("action") {
    "dispatch" =>
      Dispatch(
        account~,
        session=object.required_string("session"),
        message=object.required_json("message"),
      )
    _ => raise JsonDecodeError((path, "unknown Cloud MCP action"))
  }
}

///|
pub impl ToJson for CloudMcpRequest with fn to_json(self) {
  match self {
    Dispatch(account~, session~, message~) =>
      {
        "action": "dispatch",
        "account": Json(account),
        "session": Json(session),
        "message": message,
      }
  }
}

///|
pub extend CloudMcpRequest with Debug::{to_repr}

///|
pub extend CloudMcpRequest with Eq::{equal, not_equal}

///|
pub extend CloudMcpRequest with FromJson::{from_json}

///|
pub extend CloudMcpRequest with ToJson::{to_json}
