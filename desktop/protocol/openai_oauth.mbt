///|
/// One live OpenAI model entry returned by the ChatGPT Codex catalog for the
/// signed-in OpenAI OAuth account. No model slugs are hardcoded in the client.
#derive(Debug, Eq)
pub(all) struct OpenAIOAuthModelInfo {
  slug : String
  display_name : String
  description : String?
  context_window : Int32?
  default_reasoning_level : String?
  supported_reasoning_levels : Array[String]
  supports_images : Bool
}

///|
pub impl FromJson for OpenAIOAuthModelInfo with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "OpenAI OAuth model info")
  let supported_reasoning_levels : Array[String] = match
    object.optional_json("supported_reasoning_levels") {
    Some(value) =>
      @json.from_json(value, path=path.add_key("supported_reasoning_levels"))
    None => []
  }
  {
    slug: object.required_string("slug"),
    display_name: object.required_string("display_name"),
    description: object.optional_string("description"),
    context_window: object.optional_int("context_window"),
    default_reasoning_level: object.optional_string("default_reasoning_level"),
    supported_reasoning_levels,
    supports_images: object.optional_bool("supports_images").unwrap_or(true),
  }
}

///|
pub impl ToJson for OpenAIOAuthModelInfo with fn to_json(self) {
  let fields : Map[String, Json] = {
    "slug": Json(self.slug),
    "display_name": Json(self.display_name),
    "supported_reasoning_levels": Json(self.supported_reasoning_levels),
    "supports_images": Json(self.supports_images),
  }
  if self.description is Some(description) {
    fields["description"] = Json(description)
  }
  if self.context_window is Some(context_window) {
    fields["context_window"] = Json(context_window)
  }
  if self.default_reasoning_level is Some(level) {
    fields["default_reasoning_level"] = Json(level)
  }
  Json(fields)
}

///|
/// Public OpenAI (ChatGPT OAuth) account, sign-in flow, and live model catalog
/// status reported by the host. Access and refresh tokens never cross this
/// boundary.
#derive(Debug, Eq)
pub(all) struct OpenAIOAuthStatusPayload {
  signed_in : Bool
  account_id : String?
  email : String?
  plan_type : String?
  login_in_progress : Bool
  authorize_url : String?
  loopback_listening : Bool
  models : Array[OpenAIOAuthModelInfo]
  models_error : String?
  last_error : String?
}

///|
pub impl FromJson for OpenAIOAuthStatusPayload with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "OpenAI OAuth status")
  let models : Array[OpenAIOAuthModelInfo] = match
    object.optional_json("models") {
    Some(value) => @json.from_json(value, path=path.add_key("models"))
    None => []
  }
  {
    signed_in: object.required_bool("signed_in"),
    account_id: object.optional_string("account_id"),
    email: object.optional_string("email"),
    plan_type: object.optional_string("plan_type"),
    login_in_progress: object
    .optional_bool("login_in_progress")
    .unwrap_or(false),
    authorize_url: object.optional_string("authorize_url"),
    loopback_listening: object
    .optional_bool("loopback_listening")
    .unwrap_or(false),
    models,
    models_error: object.optional_string("models_error"),
    last_error: object.optional_string("last_error"),
  }
}

///|
pub impl ToJson for OpenAIOAuthStatusPayload with fn to_json(self) {
  let fields : Map[String, Json] = {
    "signed_in": Json(self.signed_in),
    "login_in_progress": Json(self.login_in_progress),
    "loopback_listening": Json(self.loopback_listening),
    "models": Json(self.models),
  }
  if self.account_id is Some(account_id) {
    fields["account_id"] = Json(account_id)
  }
  if self.email is Some(email) {
    fields["email"] = Json(email)
  }
  if self.plan_type is Some(plan_type) {
    fields["plan_type"] = Json(plan_type)
  }
  if self.authorize_url is Some(authorize_url) {
    fields["authorize_url"] = Json(authorize_url)
  }
  if self.models_error is Some(models_error) {
    fields["models_error"] = Json(models_error)
  }
  if self.last_error is Some(last_error) {
    fields["last_error"] = Json(last_error)
  }
  Json(fields)
}

///|
/// Manual callback URL or authorization code pasted by the user while an
/// OpenAI OAuth PKCE sign-in is in progress.
#derive(Debug, Eq)
pub(all) struct OpenAIOAuthSubmitCallbackPayload {
  input : String
}

///|
pub impl FromJson for OpenAIOAuthSubmitCallbackPayload with fn from_json(
  json,
  path,
) {
  let object = JsonObject::decode(json, path, "OpenAI OAuth callback payload")
  { input: object.required_string("input"), }
}

///|
pub impl ToJson for OpenAIOAuthSubmitCallbackPayload with fn to_json(self) {
  { "input": Json(self.input) }
}
