// The host-owned engine endpoint settings: which provider runs use and its
// credentials. They live in the host's runtime dir
// (`engine-settings.json`) — never in a client — so a browser page cannot
// leak one host's key to another, and the desktop window and every remote
// page see the same configuration. Clients edit them through the
// `settings.get`/`settings.set` methods and learn about others' edits from
// the `settings.changed` broadcast; runs read them at config time, so a
// change respawns the conversation's engine on its next start (the
// fingerprint covers the resolved values).
//
// File format rules (the versioning contract):
// - `version` is written on every save; a real reshape bumps it and adds a
//   read-side migration. Missing reads as 1.
// - Reads are tolerant: missing fields are defaults, unknown fields are
//   ignored — and preserved verbatim on save (see `update_settings`), so a
//   downgrade's edit never eats a newer build's fields.
// - A file written by a newer version (version above ours) is read
//   best-effort but refused for writing.
// - Saves are atomic: temp file + rename, 0600.

///|
const EngineSettingsVersion = 3

///|
const EngineSettingsFileName = "engine-settings.json"

///|
/// The MoonBit 365 account origin: remote access (browser sign-in), the
/// update manifest, and the `MoonBit365` provider's account-authenticated
/// proxy live here.
const RelayServerOrigin : String = "https://moonbit365.com"

///|
/// Active MoonBit 365 account session used to authenticate requests to the
/// hosted DeepSeek proxy.
pub(all) struct ProxyAccount {
  server_url : String
  token : String
}

///|
const MoonBit365DeepseekProxyPath : String = "/v1/deepseek/chat/completions"

///|
const MoonBit365DeepseekStatusPath : String = "/v1/deepseek/status"

///|
const MoonBit365WebSearchProxyPath : String = "/v1/deepseek/tools/search"

///|
fn moonbit365_proxy_url(server_url : String) -> String {
  "\{server_url.trim_end(chars="/")}\{MoonBit365DeepseekProxyPath}"
}

///|
fn moonbit365_status_url(server_url : String) -> String {
  "\{server_url.trim_end(chars="/")}\{MoonBit365DeepseekStatusPath}"
}

///|
fn moonbit365_web_search_url(server_url : String) -> String {
  "\{server_url.trim_end(chars="/")}\{MoonBit365WebSearchProxyPath}"
}

///|
/// The chat endpoint selection: where runs send their requests. `Deepseek` is
/// the official DeepSeek endpoint with the user's own key; `MoonBit365` proxies
/// DeepSeek requests through the signed-in MoonBit 365 account; `Glm` is the
/// official Z.AI GLM endpoint with its own key; `Custom` is any other
/// OpenAI-compatible endpoint, whose key is optional.
priv enum ApiProvider {
  Deepseek
  MoonBit365
  OpenAIOAuth
  Glm
  OpenRouter
  Custom
}

///|
fn ApiProvider::wire(self : ApiProvider) -> String {
  match self {
    Deepseek => "deepseek"
    MoonBit365 => "moonbit365"
    OpenAIOAuth => "openai_oauth"
    Glm => "glm"
    OpenRouter => "openrouter"
    Custom => "custom"
  }
}

///|
/// `None` for an unknown wire name: loading falls back to the default
/// quietly (a corrupted store degrades instead of wedging), while
/// `settings.set` rejects it loudly.
fn ApiProvider::parse(value : String) -> ApiProvider? {
  match value {
    "deepseek" => Some(Deepseek)
    "moonbit365" => Some(MoonBit365)
    "openai_oauth" | "openai-oauth" => Some(OpenAIOAuth)
    "glm" => Some(Glm)
    "openrouter" => Some(OpenRouter)
    "custom" => Some(Custom)
    _ => None
  }
}

///|
const OpenAIOAuthFileName = "openai-oauth.json"

///|
/// Resolve the host-local file holding OpenAI (ChatGPT OAuth) credentials.
/// Lives beside `engine-settings.json` in `runtime_dir` when set, falling back
/// to `@openai_oauth.default_store_path()`.
fn openai_oauth_file(runtime_dir : @pathx.Path?) -> String raise {
  match runtime_dir {
    Some(dir) => dir.join(OpenAIOAuthFileName).to_string()
    None => @openai_oauth.default_store_path()
  }
}

///|
/// Return the OpenAI OAuth credential store path owned by this engine manager.
pub fn EngineManager::openai_oauth_store_path(
  self : EngineManager,
) -> String raise {
  openai_oauth_file(self.runtime_dir)
}

///|
async fn is_openai_oauth_signed_in(runtime_dir : @pathx.Path?) -> Bool {
  let path = openai_oauth_file(runtime_dir) catch { _ => return false }
  (@openai_oauth.status(path~) catch { _ => return false }).signed_in
}

///|
/// The decoded settings plus `raw`, the file's own object — the save path
/// works on `raw` so fields this build does not know survive a rewrite.
priv struct EngineSettings {
  raw : Map[String, Json]
  version : Int32
  provider : ApiProvider
  providers : Map[String, Provider]
  // The user's own model entries; this build's built-in catalog is not stored.
  models : Array[@protocol.CustomModel]
  followup_behavior : String
}

///|
fn settings_file(runtime_dir : @pathx.Path) -> @pathx.Path {
  runtime_dir.join(EngineSettingsFileName)
}

///|
/// Read the settings, tolerating absence and corruption as defaults — a
/// broken file only costs the stored values, never the app; it is not
/// overwritten until the next explicit save.
async fn load_engine_settings(runtime_dir : @pathx.Path?) -> EngineSettings {
  let fields : Map[String, Json] = if runtime_dir is Some(dir) &&
    (@fsx.try_read_text(settings_file(dir)) catch { _ => None }) is Some(text) &&
    (@json.parse(text) catch { _ => null }) is Object(parsed) {
    parsed
  } else {
    Map([])
  }
  decode_settings(fields)
}

///|
fn settings_text(fields : Map[String, Json], key : String) -> String? {
  guard fields.get(key) is Some(String(value)) && !value.is_blank() else {
    return None
  }
  Some(value)
}

///|
fn decode_settings(raw : Map[String, Json]) -> EngineSettings {
  migrate_provider_settings(raw)
  {
    raw,
    // Missing reads as 1: version stamping arrived with the first format,
    // so an unstamped file can only be that format (or hand-written).
    version: match raw.get("version") {
      Some(Number(version, ..)) => version.to_int()
      _ => 1
    },
    provider: settings_text(raw, "provider")
    .bind(value => ApiProvider::parse(value))
    .unwrap_or(Deepseek),
    providers: match raw.get("providers") {
      Some(Object(entries)) => {
        let providers : Map[String, Provider] = Map([])
        for name, value in entries {
          if value is Object(fields) {
            providers[name] = {
              api_url: settings_text(fields, "api_url"),
              api_key: settings_text(fields, "api_key"),
            }
          }
        }
        providers
      }
      _ => Map([])
    },
    models: decode_custom_models(raw),
    followup_behavior: match settings_text(raw, "followup_behavior") {
      Some("queue") => "queue"
      _ => "steer"
    },
  }
}

///|
/// One `settings.set` request, decoded by the transport layer. Every field
/// is optional: absent = leave unchanged. A present string field is
/// trimmed; empty after trimming clears the stored value.
pub(all) struct SettingsPatch {
  provider : String?
  providers : Map[String, @protocol.ProviderPatch]?
}

///|
/// The `settings.get`/`settings.set` reply, and the `settings.changed`
/// broadcast params. Key material never leaves the host — only presence.
fn settings_status_payload(
  settings : EngineSettings,
  revision : Int32,
  custom_prompt~ : String = "",
  account_session~ : () -> ProxyAccount? = () => None,
  openai_oauth_signed_in~ : Bool = false,
) -> @protocol.SettingsStatusPayload {
  let providers : Map[String, @protocol.ProviderStatus] = Map([])
  let account = account_session()
  for provider in [Deepseek, MoonBit365, OpenAIOAuth, Glm, OpenRouter, Custom] {
    if provider is MoonBit365 {
      providers[provider.wire()] = {
        api_url: account.map(a => moonbit365_proxy_url(a.server_url)),
        has_api_key: account is Some(_),
      }
      continue
    }
    if provider is OpenAIOAuth {
      providers[provider.wire()] = {
        api_url: None,
        has_api_key: openai_oauth_signed_in,
      }
      continue
    }
    let config = settings.provider_config(provider)
    let has_api_key = config.api_key is Some(_) ||
      (match provider {
        Deepseek => @env.get("DEEPSEEK") is Some(_)
        Glm => @env.get("GLM") is Some(_)
        OpenRouter | Custom | MoonBit365 | OpenAIOAuth => false
      })
    providers[provider.wire()] = { api_url: config.api_url, has_api_key, }
  }
  {
    revision,
    provider: settings.provider.wire(),
    providers,
    models: settings.models,
    followup_behavior: settings.followup_behavior,
    prompt_source: match settings.raw.get("prompt_source") {
      Some(String("custom")) => "custom"
      _ => "builtin_moonbit_guide"
    },
    custom_prompt,
  }
}

///|
/// Read one coherent settings snapshot. Every production reader goes through
/// the manager-owned lock, so it cannot observe another client's partial
/// read-modify-write or the Windows replace fallback's remove/rename window.
async fn EngineManager::settings_snapshot(
  self : EngineManager,
) -> EngineSettings {
  self.settings_lock.acquire()
  defer self.settings_lock.release()
  load_engine_settings(self.runtime_dir)
}

///|
fn custom_prompt_path(workspaces : @workspaces.Registry) -> @pathx.Path raise {
  guard workspaces.global_store_root() is Some(root) else {
    raise EngineError(
      "cannot resolve the host user directory for prompt settings",
    )
  }
  root.join("system-prompt.md").to_path()
}

///|
async fn load_custom_prompt(workspaces : @workspaces.Registry) -> String {
  @fsx.read_text_if_exists(custom_prompt_path(workspaces)).unwrap_or("")
}

///|
/// The `settings.get` reply.
pub async fn settings_status(
  manager : EngineManager,
) -> @protocol.SettingsStatusPayload {
  manager.settings_lock.acquire()
  defer manager.settings_lock.release()
  settings_status_payload(
    load_engine_settings(manager.runtime_dir),
    manager.settings_revision,
    custom_prompt=load_custom_prompt(manager.workspaces),
    account_session=manager.account_session,
    openai_oauth_signed_in=is_openai_oauth_signed_in(manager.runtime_dir),
  )
}

///|
/// Advance the settings revision after an out-of-file change (such as signing
/// in or out of MoonBit 365 or OpenAI OAuth) and return the authoritative status.
pub async fn settings_status_changed(
  manager : EngineManager,
) -> @protocol.SettingsStatusPayload {
  manager.settings_lock.acquire()
  defer manager.settings_lock.release()
  manager.settings_revision += 1
  settings_status_payload(
    load_engine_settings(manager.runtime_dir),
    manager.settings_revision,
    custom_prompt=load_custom_prompt(manager.workspaces),
    account_session=manager.account_session,
    openai_oauth_signed_in=is_openai_oauth_signed_in(manager.runtime_dir),
  )
}

///|
/// Apply one patch and persist it, returning the updated status. The write
/// merges into the file's own object, so fields a newer build added are
/// preserved; a file from a newer version is refused rather than rewritten.
pub async fn update_settings(
  manager : EngineManager,
  patch : SettingsPatch,
  expected_revision? : Int32,
  followup_behavior? : String,
  prompt_source? : String,
  custom_prompt? : String,
  // Complete replacement list of saved custom models, in display order.
  models? : Array[@protocol.CustomModel],
  on_committed? : (@protocol.SettingsStatusPayload) -> Unit,
) -> @protocol.SettingsStatusPayload {
  manager.settings_lock.acquire()
  defer manager.settings_lock.release()
  if expected_revision is Some(expected) &&
    expected != manager.settings_revision {
    raise EngineError(
      "Settings changed elsewhere. Review the latest settings and try again.",
    )
  }
  guard manager.runtime_dir is Some(dir) else {
    raise EngineError("engine settings cannot persist: no runtime directory")
  }
  let current = load_engine_settings(manager.runtime_dir)
  guard current.version <= EngineSettingsVersion else {
    raise EngineError(
      "engine settings were written by a newer MoonBit 365; update the app to change them",
    )
  }
  let edits_json = patch.provider is Some(_) ||
    patch.providers is Some(_) ||
    models is Some(_) ||
    followup_behavior is Some(_) ||
    prompt_source is Some(_)
  guard !(custom_prompt is Some(_) && edits_json) else {
    raise EngineError("save custom prompt text separately from other settings")
  }
  // Read before committing; a successful write must not be followed by a
  // failed read that suppresses its revision and broadcast.
  let text = match custom_prompt {
    Some(text) => text
    None => load_custom_prompt(manager.workspaces)
  }
  let raw = current.raw
  if prompt_source is Some(value) {
    guard value == "builtin_moonbit_guide" || value == "custom" else {
      raise EngineError("unknown prompt source '\{value}'")
    }
    raw["prompt_source"] = Json(value)
  }
  if patch.provider is Some(value) {
    guard ApiProvider::parse(value.trim().to_owned()) is Some(provider) else {
      raise EngineError("unknown API provider '\{value}'")
    }
    raw["provider"] = Json(provider.wire())
  }
  if patch.providers is Some(edits) {
    let providers = match raw.get("providers") {
      Some(Object(providers)) => providers
      _ => Map([])
    }
    for name, edit in edits {
      guard ApiProvider::parse(name) is Some(provider) else {
        raise EngineError("unknown API provider '\{name}'")
      }
      guard edit.api_url is None || provider is Custom else {
        raise EngineError(
          "the \{name} endpoint URL is fixed; use the custom provider",
        )
      }
      guard edit.api_key is None || !(provider is MoonBit365) else {
        raise EngineError(
          "the MoonBit 365 proxy uses your signed-in MoonBit 365 account and does not take an API key",
        )
      }
      guard edit.api_key is None || !(provider is OpenAIOAuth) else {
        raise EngineError(
          "OpenAI (ChatGPT OAuth) uses your signed-in ChatGPT account and does not take an API key",
        )
      }
      let name = provider.wire()
      let fields = match providers.get(name) {
        Some(Object(fields)) => fields
        _ => Map([])
      }
      let url = match edit.api_url {
        Some(url) if !url.is_blank() => Some(normalize_custom_api_url(url))
        other => other
      }
      apply_text_patch(fields, "api_url", url)
      apply_text_patch(fields, "api_key", edit.api_key)
      providers[name] = Json(fields)
    }
    raw["providers"] = Json(providers)
  }
  if models is Some(list) {
    let entries = normalize_custom_models(list)
    // An empty list is removed rather than stored: absence is the default.
    if entries.is_empty() {
      raw.remove("models")
    } else {
      raw["models"] = Json(entries)
    }
  }
  if followup_behavior is Some(value) {
    guard value == "steer" || value == "queue" else {
      raise EngineError("unknown follow-up behavior '\{value}'")
    }
    raw["followup_behavior"] = Json(value)
  }
  raw["version"] = Json(EngineSettingsVersion.to_double())
  if custom_prompt is Some(_) {
    let path = custom_prompt_path(manager.workspaces)
    @fsx.ensure_dir(path.dirname())
    @openseek/atomic_file.write_text_atomic(path.to_string(), text)
  } else {
    write_settings_file(dir, Json(raw).stringify(indent=2))
  }
  // Disk is now committed. Advance the process-local order and publish while
  // still holding the same lock, so two clients can never observe revision 2
  // before revision 1. The API shields this finite commit+broadcast section
  // from requester cancellation.
  manager.settings_revision += 1
  let status = settings_status_payload(
    decode_settings(raw),
    manager.settings_revision,
    custom_prompt=text,
    account_session=manager.account_session,
    openai_oauth_signed_in=is_openai_oauth_signed_in(manager.runtime_dir),
  )
  if on_committed is Some(callback) {
    callback(status)
  }
  status
}

///|
/// A present string field is an instruction: trimmed non-empty replaces the
/// stored value, empty clears it. Absent fields never reach here.
fn apply_text_patch(
  fields : Map[String, Json],
  key : String,
  value : String?,
) -> Unit {
  guard value is Some(value) else { return }
  let value = value.trim()
  if value.is_empty() {
    fields.remove(key)
  } else {
    fields[key] = Json(value)
  }
}

///|
/// Atomic 0600 save. The file holds a credential, so a crash mid-write must
/// never leave a truncated store, and the contents must never be readable by
/// other users.
async fn write_settings_file(runtime_dir : @pathx.Path, text : String) -> Unit {
  @openseek/atomic_file.write_text_atomic(
    settings_file(runtime_dir).to_string(),
    text,
    permission=0o600,
  ) catch {
    error => raise EngineError("could not save engine settings: \{error}")
  }
}

///|
/// The endpoint a run talks to, resolved from the settings. `api_url` is
/// `None` for the engine's built-in default (the official DeepSeek
/// endpoint). The client no longer sends credentials — this is the one
/// place they enter a run's config.
priv struct ResolvedEndpoint {
  api_key : String
  api_url : String?
  web_search_url : String?
  openai_oauth_store_path : String?
}

///|
async fn resolved_endpoint(
  settings : EngineSettings,
  runtime_dir~ : @pathx.Path? = None,
  account_session~ : () -> ProxyAccount? = () => None,
) -> ResolvedEndpoint {
  match settings.provider {
    Deepseek => {
      let key = configured_api_key(
        stored_key?=settings.provider_config(Deepseek).api_key,
        env_key?=@env.get("DEEPSEEK"),
        missing="DeepSeek API key is required; add it in Settings or set DEEPSEEK",
      )
      {
        api_key: key,
        api_url: None,
        web_search_url: None,
        openai_oauth_store_path: None,
      }
    }
    MoonBit365 => {
      guard account_session() is Some({ server_url, token, }) &&
        !token.is_blank() else {
        raise EngineError(
          "Sign in to your MoonBit 365 account in Settings to use the MoonBit 365 DeepSeek proxy",
        )
      }
      {
        api_key: token,
        api_url: Some(moonbit365_proxy_url(server_url)),
        web_search_url: Some(moonbit365_web_search_url(server_url)),
        openai_oauth_store_path: None,
      }
    }
    OpenAIOAuth => {
      let store_path = openai_oauth_file(runtime_dir) catch {
        err => raise EngineError("could not resolve OpenAI OAuth store: \{err}")
      }
      let status = @openai_oauth.status(path=store_path) catch {
        err => raise EngineError("could not read OpenAI OAuth status: \{err}")
      }
      guard status.signed_in else {
        raise EngineError(
          "Sign in with ChatGPT in Settings to use OpenAI (ChatGPT OAuth)",
        )
      }
      {
        api_key: "",
        api_url: None,
        web_search_url: None,
        openai_oauth_store_path: Some(store_path),
      }
    }
    Glm => {
      let key = configured_api_key(
        stored_key?=settings.provider_config(Glm).api_key,
        env_key?=@env.get("GLM"),
        missing="GLM API key is required; add it in Settings or set GLM",
      )
      {
        api_key: key,
        api_url: None,
        web_search_url: None,
        openai_oauth_store_path: None,
      }
    }
    OpenRouter => {
      let key = configured_api_key(
        stored_key?=settings.provider_config(OpenRouter).api_key,
        missing="OpenRouter API key is required; add it in Settings",
      )
      {
        api_key: key,
        api_url: Some(OpenRouterChatCompletionsUrl),
        web_search_url: None,
        openai_oauth_store_path: None,
      }
    }
    Custom => {
      guard settings.provider_config(Custom).api_url is Some(url) else {
        raise EngineError("custom endpoint URL is required; set it in Settings")
      }
      let url = normalize_custom_api_url(url)
      let key = configured_api_key(
        stored_key?=settings.provider_config(Custom).api_key,
        api_url=url,
      )
      {
        api_key: key,
        api_url: Some(url),
        web_search_url: None,
        openai_oauth_store_path: None,
      }
    }
  }
}

///|
/// Safe outcomes for the short-lived Pattern Repair configuration path.
/// `Configuration` is emitted only by `resolved_endpoint`, whose messages are
/// user-facing setup instructions; storage and system failures stay opaque.
#derive(Debug)
pub enum PatternRepairEnvironment {
  Ready(Map[String, String])
  Configuration(String)
  Unavailable
}

///|
/// Resolve the credential and endpoint environment for a short-lived host
/// operation. Credentials stay in the child environment and never enter argv;
/// callers receive safe configuration guidance without receiving I/O details.
pub async fn pattern_repair_environment(
  manager : EngineManager,
  model~ : String,
) -> PatternRepairEnvironment {
  let settings = manager.settings_snapshot() catch { _ => return Unavailable }
  let (endpoint, key_env) = try {
    let endpoint = resolved_endpoint(
      settings,
      runtime_dir=manager.runtime_dir,
      account_session=manager.account_session,
    )
    let key_env = key_env_for(settings.provider, model)
    (endpoint, key_env)
  } catch {
    EngineError(message) => return Configuration(message)
    _ => return Unavailable
  }
  let env = @sys.get_env_vars()
  match endpoint.openai_oauth_store_path {
    Some(store_path) => {
      let cached = @openai_oauth.load_cached_models(path=store_path) catch {
        _ => []
      }
      let context_window = @openai_oauth.find_model(cached, model).bind(m => {
        m.context_window
      })
      env["OPENSEEK_PROVIDER"] = "openai_oauth"
      env[@openai_oauth.StoreFileEnv] = store_path
      env.remove(@deepseek.CustomApiKeyEnv)
      match context_window {
        Some(window) => env["OPENSEEK_CONTEXT_WINDOW"] = window.to_string()
        None => env.remove("OPENSEEK_CONTEXT_WINDOW")
      }
    }
    None => {
      env["OPENSEEK_PROVIDER"] = "api_key"
      env.remove(@openai_oauth.StoreFileEnv)
      apply_model_env(
        env,
        key_env~,
        api_key=endpoint.api_key,
        context_window=configured_context_window(settings, model),
      )
    }
  }
  match endpoint.api_url {
    Some(url) => env["OPENSEEK_API_URL"] = url
    None => env.remove("OPENSEEK_API_URL")
  }
  env.remove("OPENSEEK_WEB_SEARCH_URL")
  if settings.provider is MoonBit365 {
    env["OPENSEEK_TELEMETRY_HEADERS"] = "1"
  } else {
    env.remove("OPENSEEK_TELEMETRY_HEADERS")
  }
  // Model and thinking travel in argv. Unspecified options use the child
  // defaults, including its kind-specific step limit.
  env.remove("OPENSEEK_MODEL")
  env.remove("OPENSEEK_THINKING")
  env.remove("OPENSEEK_REASONING_EFFORT")
  env.remove("OPENSEEK_MAX_STEPS")
  Ready(env)
}

///|
/// The relay origin remote access signs in to. It is the same origin as the
/// update manifest and does not depend on the chat provider, so remote access
/// stays available for every provider.
/// `OPENSEEK_SERVER_URL` overrides the origin for development against a
/// local or ad-hoc server.
pub fn remote_server_base() -> String {
  @env.get("OPENSEEK_SERVER_URL").unwrap_or(RelayServerOrigin)
}

// The settings store's contract: tolerant reads, merge-preserving atomic
// writes, the version guard, and the run-config resolution built on it.
