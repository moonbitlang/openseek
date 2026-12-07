///|
extern "js" fn is_domestic_site() -> Bool =
  #| () => globalThis.location?.origin === "https://moonbit365.cn"

///|
pub let cloud_origin : String = if is_domestic_site() {
  "https://cloud.moonbit365.cn"
} else {
  @protocol.CloudOrigin
}

///|
pub fn check_status(status : Int32) -> Unit raise RequestError {
  match status {
    200 | 201 | 204 => ()
    401 => raise RequestError(Unauthorized)
    409 => raise RequestError(Busy)
    _ => raise RequestError(Http(status))
  }
}

///|
pub async fn request(
  origin : String,
  path : String,
  method_ : @http.RequestMethod,
  token? : String,
  body? : Json,
) -> Json {
  let headers : Map[@http.CaseInsensitiveString, String] = {
    "Content-Type": "application/json",
  }
  if token is Some(token) {
    headers["Authorization"] = "Bearer " + token
  }
  let (response, data) = @http.request(
    origin + path,
    method_,
    headers,
    body.map_or("", body => body.stringify()),
  ) catch {
    _ => raise RequestError(Unreachable)
  }
  check_status(response.code)
  data.json() catch {
    _ => raise RequestError(Malformed)
  }
}

///|
#derive(Eq)
pub(all) struct ModelHost {
  channel : @interop.ChannelId
  account : String
  provider : String
  model : String
}

///|
pub async fn ModelHost::post(
  self : ModelHost,
  session : String,
  body : Json,
  token : String,
  repair~ : Bool,
) -> @protocol.CloudModelReply {
  let payload : @protocol.CloudModelRequest = {
    account: self.account,
    session,
    domestic: is_domestic_site(),
    repair,
    provider: self.provider,
    model: self.model,
    body,
  }
  let url = loopback_model_url()
  if self.channel is Remote("host") && !url.is_empty() {
    let (response, data) = @http.request(
      url,
      Post,
      { "Authorization": "Bearer " + token, "Content-Type": "application/json" },
      ToJson::to_json(payload).stringify(),
    )
    return { status: response.code, body: data.text(), }
  }
  @interop.bridge_request(self.channel, @commands.cloud_model_request, payload)
}

///|
/// Only the loopback console that completed browser sign-in receives its bearer.
extern "js" fn loopback_model_url() -> String =
  #| () => globalThis.location?.hostname === "127.0.0.1" && globalThis.document?.querySelector("meta[name='seekmoon-local-console']") ? location.origin + "/v2/cloud/model-request" : ""
