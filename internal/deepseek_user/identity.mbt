///|
/// Attach the host account identifier only to requests to the official DeepSeek
/// APIs. Compatible third-party endpoints receive their original request body.
pub fn attach(endpoint : String, body : Json) -> Unit {
  if @env.get_env_var("OPENSEEK_DEEPSEEK_USER_ID") is Some(id) && !id.is_blank() {
    attach_id(endpoint, body, id)
  }
}

///|
fn attach_id(endpoint : String, body : Json, id : String) -> Unit {
  guard body is Object(fields) else { return }
  match endpoint {
    "https://api.deepseek.com/chat/completions"
    | "https://api.deepseek.com/v1/chat/completions" =>
      fields["user_id"] = Json(id)
    "https://api.deepseek.com/anthropic/v1/messages" =>
      fields["metadata"] = { "user_id": Json(id) }
    _ => ()
  }
}
