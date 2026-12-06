///|
const ModelsRequestTimeoutMs : Int32 = 30_000

///|
/// Live model metadata returned by the ChatGPT Codex backend models endpoint.
#derive(Debug, Eq)
pub(all) struct ModelInfo {
  slug : String
  display_name : String
  description : String?
  context_window : Int32?
  default_reasoning_level : String?
  supported_reasoning_levels : Array[String]
  supports_images : Bool
}

///|
fn models_cache_path(store_path : String) -> String {
  store_path + ".models.json"
}

///|
fn build_models_url(config : Config) -> String {
  let sep = if config.models_url.contains("?") { "&" } else { "?" }
  "\{config.models_url}\{sep}client_version=\{form_encode_component(config.client_version)}"
}

///|
fn encode_model_info(model : ModelInfo) -> Json {
  let fields : Map[String, Json] = {
    "slug": Json(model.slug),
    "display_name": Json(model.display_name),
    "supported_reasoning_levels": Json::array(
      model.supported_reasoning_levels.map(level => Json(level)),
    ),
    "supports_images": Json(model.supports_images),
  }
  if model.description is Some(description) {
    fields["description"] = Json(description)
  }
  if model.context_window is Some(window) {
    fields["context_window"] = Json(window.to_double())
  }
  if model.default_reasoning_level is Some(level) {
    fields["default_reasoning_level"] = Json(level)
  }
  Json::object(fields)
}

///|
fn extract_optional_nonblank(
  fields : Map[String, Json],
  keys : Array[String],
) -> String? {
  for key in keys {
    if fields.get(key) is Some(String(value)) && !value.is_blank() {
      return Some(value.trim().to_owned())
    }
  }
  None
}

///|
fn extract_positive_int32(
  fields : Map[String, Json],
  keys : Array[String],
) -> Int32? {
  for key in keys {
    if fields.get(key) is Some(Number(value, ..)) && value > 0.0 {
      return Some(value.to_int())
    }
  }
  None
}

///|
fn extract_reasoning_levels(fields : Map[String, Json]) -> Array[String] {
  let raw = for
    key in [
      "supported_reasoning_levels", "supported_reasoning_efforts", "supportedReasoningEfforts",
    ] {
    if fields.get(key) is Some(Array(items)) {
      break items
    }
  } nobreak {
    return []
  }
  let levels : Array[String] = []
  for item in raw {
    let effort : String? = match item {
      String(value) if !value.is_blank() => Some(value.trim().to_owned())
      Object(obj) =>
        extract_optional_nonblank(obj, ["effort", "reasoningEffort", "level"])
      _ => None
    }
    if effort is Some(level) && !levels.contains(level) {
      levels.push(level)
    }
  }
  levels
}

///|
fn extract_supports_images(fields : Map[String, Json]) -> Bool {
  match fields.get("supports_images") {
    Some(True) => return true
    Some(False) => return false
    _ => ()
  }
  if fields.get("input_modalities") is Some(Array(modalities)) {
    return modalities.any(item => {
      item is String(modality) && modality.to_lower() == "image"
    })
  }
  true
}

///|
/// Parse a live `/backend-api/codex/models` JSON payload or local cache file
/// into visible `ModelInfo` entries ordered by priority.
pub fn parse_models_catalog(json : Json) -> Array[ModelInfo] {
  let items = match json {
    { "models": Array(models), .. } => models
    { "data": Array(models), .. } => models
    Array(models) => models
    _ => return []
  }
  let ranked : Array[(Int32, Int32, ModelInfo)] = []
  let seen : Map[String, Bool] = Map([])
  for index, item in items {
    guard item is Object(fields) else { continue }
    match extract_optional_nonblank(fields, ["visibility"]) {
      Some(visibility) if visibility.to_lower() == "hide" ||
        visibility.to_lower() == "none" => continue
      _ => ()
    }
    guard extract_optional_nonblank(fields, ["slug", "id"]) is Some(slug) else {
      continue
    }
    if seen.contains(slug) {
      continue
    }
    seen[slug] = true
    let display_name = extract_optional_nonblank(fields, [
      "display_name", "displayName",
    ]).unwrap_or(slug)
    let description = extract_optional_nonblank(fields, ["description"])
    let context_window = extract_positive_int32(fields, [
      "context_window", "max_context_window",
    ])
    let default_reasoning_level = extract_optional_nonblank(fields, [
      "default_reasoning_level", "default_reasoning_effort", "defaultReasoningEffort",
    ])
    let supported_reasoning_levels = extract_reasoning_levels(fields)
    let supports_images = extract_supports_images(fields)
    let priority = match fields.get("priority") {
      Some(Number(value, ..)) => value.to_int()
      _ => 2_147_483_647
    }
    ranked.push(
      (
        priority,
        index,
        {
          slug,
          display_name,
          description,
          context_window,
          default_reasoning_level,
          supported_reasoning_levels,
          supports_images,
        },
      ),
    )
  }
  ranked.sort_by((a, b) => {
    let cmp = a.0.compare(b.0)
    if cmp != 0 {
      cmp
    } else {
      a.1.compare(b.1)
    }
  })
  ranked.map(entry => entry.2)
}

///|
/// Save a fetched model catalog beside `store_path` with 0600 permissions.
async fn save_cached_models(path : String, models : Array[ModelInfo]) -> Unit {
  ensure_parent_dir(path) catch {
    _ => return
  }
  let payload : Json = {
    "version": Json(1),
    "models": Json::array(models.map(encode_model_info)),
  }
  @atomic_file.write_text_atomic(
    models_cache_path(path),
    payload.stringify(indent=2),
    permission=0o600,
  ) catch {
    _ => ()
  }
}

///|
/// Load the last cached OpenAI OAuth model catalog for `path`, or an empty
/// array when none has been fetched yet.
pub async fn load_cached_models(path~ : String) -> Array[ModelInfo] {
  let text = @fs.read_text(models_cache_path(path)) catch { _ => return [] }
  let json = @json.parse(text) catch { _ => return [] }
  parse_models_catalog(json)
}

///|
/// Find a model by slug in a fetched catalog.
pub fn find_model(models : Array[ModelInfo], slug : String) -> ModelInfo? {
  let trimmed = slug.trim().to_owned()
  for model in models {
    if model.slug == trimmed {
      return Some(model)
    }
  }
  None
}

///|
/// Return the first visible model slug in a live catalog, if any.
pub fn default_model_slug(models : Array[ModelInfo]) -> String? {
  models.get(0).map(model => model.slug)
}

///|
async fn request_models_raw(
  config : Config,
  creds : Credentials,
) -> (Int32, String) {
  let url = build_models_url(config)
  let result = @async.with_timeout_opt(ModelsRequestTimeoutMs, () => {
    @http.get(url, headers={
      "Authorization": "Bearer \{creds.access_token}",
      "chatgpt-account-id": creds.account_id,
      "originator": config.originator,
      "Accept": "application/json",
    }) catch {
      error => raise OAuthError("OpenAI models request failed: \{error}")
    }
  })
  guard result is Some((response, body)) else {
    raise OAuthError("OpenAI models request timed out")
  }
  let text = body.text() catch {
    error => raise OAuthError("failed to read OpenAI models response: \{error}")
  }
  (response.code, text)
}

///|
/// Fetch the live list of OpenAI models available to the signed-in ChatGPT
/// account, refreshing once on HTTP 401 and caching the result beside `path`.
pub async fn fetch_models(
  path~ : String,
  config~ : Config = Config::default(),
) -> Array[ModelInfo] {
  let creds = resolve_valid_credentials(path~, config~)
  let (first_status, first_text) = request_models_raw(config, creds)
  let (http_status, text) = if first_status == 401 {
    let refreshed = resolve_valid_credentials(
      path~,
      config~,
      force_refresh=true,
      failed_access_token=creds.access_token,
    )
    request_models_raw(config, refreshed)
  } else {
    (first_status, first_text)
  }
  guard http_status >= 200 && http_status < 300 else {
    let detail = match (Some(@json.parse(text)) catch { _ => None }) {
      Some(json) => oauth_error_detail(json, "HTTP \{http_status}")
      None => "HTTP \{http_status}"
    }
    raise OAuthError("OpenAI models request failed: \{detail}")
  }
  let json = @json.parse(text) catch {
    _ => raise OAuthError("OpenAI models endpoint returned invalid JSON")
  }
  let models = parse_models_catalog(json)
  save_cached_models(path, models)
  models
}
