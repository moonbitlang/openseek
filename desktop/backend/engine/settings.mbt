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
/// The SeekMoon relay origin: remote access (browser sign-in) and the
/// update manifest live here. The hosted chat proxy that used to live on
/// this origin is retired — runs are bring-your-own-key only — so this
/// origin no longer serves any chat-completions traffic.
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
/// OpenAI-compatible endpoint, whose key is optional. The retired hosted proxy
/// names (`openseek` / `openseek-staging`) still parse as `Deepseek` so old
/// settings files and old clients degrade cleanly.
priv enum ApiProvider {
  Deepseek
  MoonBit365
  OpenAIOAuth
  Glm
  OpenRouter
  Custom
  Ollama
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
    Ollama => "ollama"
  }
}

///|
/// `None` for an unknown wire name: loading falls back to the default
/// quietly (a corrupted store degrades instead of wedging), while
/// `settings.set` rejects it loudly. The retired hosted provider names are
/// accepted aliases of `Deepseek` — a stored proxy selection (or a legacy
/// client's migration) must land on the BYOK default, never on a rejected
/// write.
fn ApiProvider::parse(value : String) -> ApiProvider? {
  match value {
    "openseek" | "openseek-staging" | "deepseek" => Some(Deepseek)
    "moonbit365" => Some(MoonBit365)
    "openai_oauth" | "openai-oauth" => Some(OpenAIOAuth)
    "glm" => Some(Glm)
    "openrouter" => Some(OpenRouter)
    "custom" => Some(Custom)
    "ollama" => Some(Ollama)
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
  for
    provider in [
      Deepseek,
      MoonBit365,
      OpenAIOAuth,
      Glm,
      OpenRouter,
      Custom,
      Ollama,
    ] {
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
        OpenRouter | Custom | Ollama | MoonBit365 | OpenAIOAuth => false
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
      guard edit.api_url is None || provider is (Custom | Ollama) else {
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
        Some(url) if !url.is_blank() =>
          Some(
            if provider is Ollama {
              normalize_ollama_api_url(url)
            } else {
              normalize_custom_api_url(url)
            },
          )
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
  // Version 2 retired the WSL engine mode. A settings write also removes the
  // old group so the durable file no longer advertises an ignored capability.
  raw.remove("wsl")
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
    Ollama => {
      // A local Ollama server needs no key, so an unset stored key resolves to
      // the placeholder exactly as the Custom provider's keyless path does.
      let url = match settings.provider_config(Ollama).api_url {
        Some(url) if !url.is_blank() => normalize_ollama_api_url(url)
        _ => OllamaDefaultApiUrl
      }
      let key = configured_api_key(
        stored_key?=settings.provider_config(Ollama).api_key,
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
      env["OPENSEEK_PROVIDER"] = if settings.provider is Ollama {
        "ollama"
      } else {
        "api_key"
      }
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
/// The SeekMoon relay origin remote access signs in to. The relay is a
/// SeekMoon-hosted service on the same origin as the update manifest, and
/// it no longer depends on the chat provider — only the chat proxy was
/// retired, so remote access stays available for every provider.
/// `OPENSEEK_SERVER_URL` overrides the origin for development against a
/// local or ad-hoc server.
pub fn remote_server_base() -> String {
  @env.get("OPENSEEK_SERVER_URL").unwrap_or(RelayServerOrigin)
}

// The settings store's contract: tolerant reads, merge-preserving atomic
// writes, the version guard, and the run-config resolution built on it.

///|
async fn with_settings_dir(
  body : async (@pathx.Path, EngineManager) -> Unit,
) -> Unit {
  // The status payload reads the DEEPSEEK/GLM fallbacks from the process
  // environment; hold them steady so the expectations here cannot depend on
  // the developer's shell. Those variables are process-global while async
  // tests run concurrently, so the package's ambient-environment lock has to
  // cover the whole fixture: unsetting them here is worthless if a sibling
  // test sets its own key while a body is mid-assertion. Callers must
  // therefore not hold the lock themselves — it is not reentrant — and
  // should do their own ambient-environment work inside `body` instead.
  ambient_env_test_lock.acquire()
  defer ambient_env_test_lock.release()
  let previous_key = @sys.get_env_var("DEEPSEEK")
  @sys.unset_env_var("DEEPSEEK")
  let previous_glm_key = @sys.get_env_var("GLM")
  @sys.unset_env_var("GLM")
  defer (if previous_glm_key is Some(value) { @sys.set_env_var("GLM", value) })
  defer (if previous_key is Some(value) { @sys.set_env_var("DEEPSEEK", value) })
  let dir : @pathx.Path = Path(@fs.tmpdir(prefix="openseek-settings-"))
  defer (@fs.remove(dir.to_string(), recursive=true) catch { _ => () })
  let workspaces = @workspaces.Registry(home=dir)
  body(dir, new_engine_manager("openseek", runtime_dir=dir, workspaces~))
}

///|
async test "host prompt settings preserve literal text and publish only committed changes" {
  with_settings_dir((dir, manager) => {
    let empty : SettingsPatch = { provider: None, providers: None, }
    let committed : Array[Int32] = []
    let custom = "  Host instructions\n中文\n"
    let saved = update_settings(manager, empty, custom_prompt=custom, on_committed=status => {
      committed.push(status.revision)
    })
    assert_eq(saved.custom_prompt, custom)
    assert_eq(@fsx.read_text(custom_prompt_path(manager.workspaces)), custom)
    assert_false(@fsx.exists(settings_file(dir)))
    for source in ["custom", "builtin_moonbit_guide", "custom"] {
      let selected = update_settings(manager, empty, prompt_source=source)
      assert_eq(selected.prompt_source, source)
      assert_eq(selected.custom_prompt, custom)
    }
    let another = new_engine_manager(
      "openseek",
      runtime_dir=dir,
      workspaces=manager.workspaces,
    )
    assert_eq(settings_status(another).custom_prompt, custom)
    assert_eq(settings_status(another).prompt_source, "custom")
    assert_eq(
      update_settings(manager, empty, custom_prompt="").custom_prompt,
      "",
    )
    let revision = manager.settings_revision
    let rejected = try {
      ignore(
        update_settings(
          manager,
          empty,
          custom_prompt="not committed",
          prompt_source="custom",
        ),
      )
      false
    } catch {
      _ => true
    }
    assert_true(rejected)
    assert_eq(manager.settings_revision, revision)
    assert_eq(@fsx.read_text(custom_prompt_path(manager.workspaces)), "")
    @fs.remove(custom_prompt_path(manager.workspaces).to_string())
    @fs.mkdir(custom_prompt_path(manager.workspaces).to_string())
    let failed = try {
      ignore(
        update_settings(
          manager,
          empty,
          custom_prompt="cannot replace directory",
          on_committed=status => committed.push(status.revision),
        ),
      )
      false
    } catch {
      _ => true
    }
    assert_true(failed)
    assert_eq(committed, [saved.revision])
    assert_eq(manager.settings_revision, revision)
    // Existing-session run settings do not depend on reading global prompt text.
    let settings = manager.settings_snapshot()
    assert_true(settings.provider is Deepseek)
  })
}

///|
async test "missing settings read as the BYOK defaults" {
  with_settings_dir((_dir, manager) => {
    let settings = load_engine_settings(manager.runtime_dir)
    assert_true(settings.provider is Deepseek)
    assert_true(settings.provider_config(Deepseek).api_key is None)
    json_inspect(settings_status(manager), content={
      "revision": 0,
      "provider": "deepseek",
      "providers": {
        "deepseek": { "has_api_key": false },
        "moonbit365": { "has_api_key": false },
        "openai_oauth": { "has_api_key": false },
        "glm": { "has_api_key": false },
        "openrouter": { "has_api_key": false },
        "custom": { "has_api_key": false },
        "ollama": { "has_api_key": false },
      },
      "followup_behavior": "steer",
      "prompt_source": "builtin_moonbit_guide",
      "custom_prompt": "",
    })
  })
}

///|
async test "the DEEPSEEK env fallback reads as a usable key" {
  with_settings_dir((_dir, manager) => {
    // The engine resolves DEEPSEEK when no key is stored; the status must
    // agree, or the frontend blocks Send on an endpoint that runs fine.
    @sys.set_env_var("DEEPSEEK", "sk-env")
    defer @sys.unset_env_var("DEEPSEEK")
    json_inspect(settings_status(manager), content={
      "revision": 0,
      "provider": "deepseek",
      "providers": {
        "deepseek": { "has_api_key": true },
        "moonbit365": { "has_api_key": false },
        "openai_oauth": { "has_api_key": false },
        "glm": { "has_api_key": false },
        "openrouter": { "has_api_key": false },
        "custom": { "has_api_key": false },
        "ollama": { "has_api_key": false },
      },
      "followup_behavior": "steer",
      "prompt_source": "builtin_moonbit_guide",
      "custom_prompt": "",
    })
  })
}

///|
async test "a saved key round-trips as presence, never as text" {
  with_settings_dir((dir, manager) => {
    let status = update_settings(manager, {
      provider: Some("deepseek"),
      providers: Some({
        "deepseek": { api_url: None, api_key: Some("  sk-secret  "), },
      }),
    })
    json_inspect(status, content={
      "revision": 1,
      "provider": "deepseek",
      "providers": {
        "deepseek": { "has_api_key": true },
        "moonbit365": { "has_api_key": false },
        "openai_oauth": { "has_api_key": false },
        "glm": { "has_api_key": false },
        "openrouter": { "has_api_key": false },
        "custom": { "has_api_key": false },
        "ollama": { "has_api_key": false },
      },
      "followup_behavior": "steer",
      "prompt_source": "builtin_moonbit_guide",
      "custom_prompt": "",
    })
    // The status never carries the key; the file carries it trimmed.
    assert_false(status.to_json().stringify().contains("sk-secret"))
    let text = @fsx.read_text(settings_file(dir))
    assert_true(text.contains("\"sk-secret\""))
    let reloaded = load_engine_settings(manager.runtime_dir)
    assert_true(reloaded.provider_config(Deepseek).api_key is Some("sk-secret"))
    assert_true(reloaded.provider is Deepseek)
  })
}

///|
async test "retired hosted providers converge on the DeepSeek default" {
  with_settings_dir((dir, manager) => {
    // A store left behind by a hosted-API build must not wedge: it reads
    // as the BYOK default, which needs a key and therefore routes to
    // Settings.
    @fsx.write_text(settings_file(dir), "{\"provider\": \"openseek\"}")
    assert_true(load_engine_settings(manager.runtime_dir).provider is Deepseek)
    // A write carrying a retired name (e.g. from an older client) is
    // accepted and persisted as the default it means now.
    let status = update_settings(manager, {
      provider: Some("openseek-staging"),
      providers: None,
    })
    json_inspect(status, content={
      "revision": 1,
      "provider": "deepseek",
      "providers": {
        "deepseek": { "has_api_key": false },
        "moonbit365": { "has_api_key": false },
        "openai_oauth": { "has_api_key": false },
        "glm": { "has_api_key": false },
        "openrouter": { "has_api_key": false },
        "custom": { "has_api_key": false },
        "ollama": { "has_api_key": false },
      },
      "followup_behavior": "steer",
      "prompt_source": "builtin_moonbit_guide",
      "custom_prompt": "",
    })
    let text = @fsx.read_text(settings_file(dir))
    assert_true(text.contains("\"provider\": \"deepseek\""))
    // Remote access is a SeekMoon relay service and no longer depends on
    // the chat provider, so it stays on the production origin.
    assert_eq(remote_server_base(), "https://moonbit365.com")
  })
}

///|
async test "a present-but-blank field clears the stored value" {
  with_settings_dir((_dir, manager) => {
    let _ = update_settings(manager, {
      provider: Some("custom"),
      providers: Some({
        "custom": {
          api_url: Some("https://proxy.example/chat/completions"),
          api_key: Some("sk-custom"),
        },
      }),
    })
    let status = update_settings(manager, {
      provider: None,
      providers: Some({ "custom": { api_url: Some("   "), api_key: Some(""), } }),
    })
    json_inspect(status, content={
      "revision": 2,
      "provider": "custom",
      "providers": {
        "deepseek": { "has_api_key": false },
        "moonbit365": { "has_api_key": false },
        "openai_oauth": { "has_api_key": false },
        "glm": { "has_api_key": false },
        "openrouter": { "has_api_key": false },
        "custom": { "has_api_key": false },
        "ollama": { "has_api_key": false },
      },
      "followup_behavior": "steer",
      "prompt_source": "builtin_moonbit_guide",
      "custom_prompt": "",
    })
  })
}

///|
async test "a save removes the retired WSL settings group" {
  with_settings_dir((dir, manager) => {
    @fsx.write_text(
      settings_file(dir),
      "{\"version\": 1, \"provider\": \"deepseek\", \"wsl\": {\"enabled\": true, \"distro\": \"Ubuntu\"}}",
    )
    let _ = update_settings(manager, {
      provider: None,
      providers: Some({
        "deepseek": { api_url: None, api_key: Some("sk-kept"), },
      }),
    })
    guard @json.parse(@fsx.read_text(settings_file(dir))) is Object(fields) else {
      fail("settings file is not valid JSON")
    }
    assert_true(fields.get("wsl") is None)
    assert_true(
      fields.get("version") is Some(Number(version, ..)) &&
      version.to_int() == EngineSettingsVersion,
    )
  })
}

///|
async test "concurrent disjoint settings patches merge and publish in revision order" {
  with_settings_dir((dir, manager) => {
    let committed : Array[Int32] = []
    let ready : @async.Queue[Unit] = Queue(kind=Blocking(2))
    // Queue both callers behind the manager lock so the test exercises the
    // same contended path as two remote clients instead of relying on I/O
    // scheduling to happen to overlap them.
    manager.settings_lock.acquire()
    @async.with_task_group(group => {
      let endpoint = group.spawn(() => {
        ready.put(())
        update_settings(
          manager,
          {
            provider: Some("deepseek"),
            providers: Some({
              "deepseek": { api_url: None, api_key: Some("sk-concurrent"), },
            }),
          },
          on_committed=status => committed.push(status.revision),
        )
      })
      let custom = group.spawn(() => {
        ready.put(())
        update_settings(
          manager,
          {
            provider: None,
            providers: Some({
              "custom": {
                api_url: Some("https://custom.example/chat"),
                api_key: Some("sk-custom"),
              },
            }),
          },
          on_committed=status => committed.push(status.revision),
        )
      })
      ready.get()
      ready.get()
      manager.settings_lock.release()
      let endpoint_status = endpoint.wait()
      let custom_status = custom.wait()
      let revisions = [endpoint_status.revision, custom_status.revision]
      revisions.sort()
      assert_eq(revisions, [1, 2])
    })
    assert_eq(committed, [1, 2])
    let text = @fsx.read_text(settings_file(dir))
    guard @json.parse(text) is Object(fields) else {
      fail("settings file is not valid JSON")
    }
    assert_true(fields.get("provider") is Some(String("deepseek")))
    let stored = decode_settings(fields)
    assert_true(
      stored.provider_config(Deepseek).api_key is Some("sk-concurrent"),
    )
    assert_true(
      stored.provider_config(Custom).api_url
      is Some("https://custom.example/chat"),
    )
    assert_true(stored.provider_config(Custom).api_key is Some("sk-custom"))
    // Revision is a host-process epoch, not a persistence-format change.
    assert_true(fields.get("revision") is None)
    assert_eq(settings_status(manager).revision, 2)
  })
}

///|
async test "saves preserve fields a newer build added" {
  with_settings_dir((dir, manager) => {
    @fsx.write_text(
      settings_file(dir),
      "{\"version\": 1, \"future_field\": \"kept\", \"provider\": \"deepseek\"}",
    )
    let _ = update_settings(manager, {
      provider: None,
      providers: Some({
        "deepseek": { api_url: None, api_key: Some("sk-new"), },
      }),
    })
    let text = @fsx.read_text(settings_file(dir))
    assert_true(text.contains("\"future_field\""))
    assert_true(text.contains("\"kept\""))
    // The untouched provider survives the patch too.
    let reloaded = load_engine_settings(manager.runtime_dir)
    assert_true(reloaded.provider is Deepseek)
    assert_true(reloaded.provider_config(Deepseek).api_key is Some("sk-new"))
  })
}

///|
async test "a newer-version file is read best-effort but never rewritten" {
  with_settings_dir((dir, manager) => {
    @fsx.write_text(
      settings_file(dir),
      "{\"version\": 99, \"provider\": \"deepseek\", \"providers\": {\"deepseek\": {\"api_key\": \"sk-kept\"}}}",
    )
    // Reads still surface what this build understands.
    let settings = load_engine_settings(manager.runtime_dir)
    assert_true(settings.provider is Deepseek)
    assert_true(settings.provider_config(Deepseek).api_key is Some("sk-kept"))
    // Writes are refused so a downgrade cannot eat the newer schema.
    let refused = try
      update_settings(manager, { provider: Some("openseek"), providers: None, })
    catch {
      EngineError(message) => message
      _ => ""
    } noraise {
      _ => ""
    }
    assert_true(refused.contains("newer"))
    let text = @fsx.read_text(settings_file(dir))
    assert_true(text.contains("\"version\": 99"))
  })
}

///|
async test "an unknown provider is refused on write, defaulted on read" {
  with_settings_dir((dir, manager) => {
    let refused = try
      update_settings(manager, { provider: Some("acme"), providers: None, })
    catch {
      EngineError(message) => message
      _ => ""
    } noraise {
      _ => ""
    }
    assert_true(refused.contains("unknown API provider"))
    // A corrupted store degrades to the BYOK default.
    @fsx.write_text(settings_file(dir), "{\"provider\": \"acme\"}")
    assert_true(load_engine_settings(manager.runtime_dir).provider is Deepseek)
  })
}

///|
async test "a corrupt file reads as defaults and survives until a save" {
  with_settings_dir((dir, manager) => {
    @fsx.write_text(settings_file(dir), "{ not json")
    let settings = load_engine_settings(manager.runtime_dir)
    assert_true(settings.provider is Deepseek)
    // Nothing rewrote the broken file behind the user's back.
    assert_eq(@fsx.read_text(settings_file(dir)), "{ not json")
  })
}

///|
async test "run config resolves the endpoint from the stored provider" {
  with_settings_dir((dir, manager) => {
    // A run needs a workspace before it can resolve anything else. This test
    // is about the endpoint the stored provider yields, so any attached
    // directory serves.
    let workspace = attach_run_workspace(manager.workspaces, dir)
    let _ = update_settings(manager, {
      provider: Some("deepseek"),
      providers: Some({
        "deepseek": { api_url: None, api_key: Some("sk-stored"), },
      }),
    })
    let config = run_config(manager, {
      system_prompt: None,
      images: [],
      task: "hello",
      submission_id: None,
      model: None,
      thinking: None,
      reasoning_effort: None,
      approval: None,
      max_steps: None,
      session: "s-settings-default",
      workspace: Some(workspace),
    })
    // The official endpoint is the engine default: no URL override.
    assert_true(config.api_url is None)
    assert_eq(config.api_key, "sk-stored")
    assert_eq(config.key_env, "DEEPSEEK")
    // The GLM provider resolves its own stored key into the GLM variable and
    // defaults the run to a GLM model, still on the engine's built-in
    // endpoint for it.
    let previous_model = @sys.get_env_var("OPENSEEK_MODEL")
    @sys.unset_env_var("OPENSEEK_MODEL")
    defer (if previous_model is Some(value) {
      @sys.set_env_var("OPENSEEK_MODEL", value)
    })
    let _ = update_settings(manager, {
      provider: Some("glm"),
      providers: Some({ "glm": { api_url: None, api_key: Some("glm-stored"), } }),
    })
    let glm = run_config(manager, {
      system_prompt: None,
      images: [],
      task: "hello",
      submission_id: None,
      model: None,
      thinking: None,
      reasoning_effort: None,
      approval: None,
      max_steps: None,
      session: "s-settings-glm",
      workspace: Some(workspace),
    })
    assert_true(glm.api_url is None)
    assert_eq(glm.api_key, "glm-stored")
    assert_eq(glm.key_env, "GLM")
    assert_eq(glm.model, "glm-5.3")
    let _ = update_settings(manager, {
      provider: Some("custom"),
      providers: Some({
        "custom": {
          api_url: Some("https://proxy.example/chat/completions"),
          api_key: None,
        },
      }),
    })
    let custom = run_config(manager, {
      system_prompt: None,
      images: [],
      task: "hello",
      submission_id: None,
      model: None,
      thinking: None,
      reasoning_effort: None,
      approval: None,
      max_steps: None,
      session: "s-settings-custom",
      workspace: Some(workspace),
    })
    assert_true(
      custom.api_url is Some("https://proxy.example/chat/completions"),
    )
    // A custom endpoint without a key gets the placeholder, never the
    // stored DeepSeek key.
    assert_eq(custom.api_key, PlaceholderApiKey)
    assert_eq(custom.key_env, "DEEPSEEK")
  })
}

///|
async test "the GLM provider stores its own key and reports presence" {
  with_settings_dir((_dir, manager) => {
    let status = update_settings(manager, {
      provider: Some("glm"),
      providers: Some({
        "glm": { api_url: None, api_key: Some("  glm-secret  "), },
      }),
    })
    json_inspect(status, content={
      "revision": 1,
      "provider": "glm",
      "providers": {
        "deepseek": { "has_api_key": false },
        "moonbit365": { "has_api_key": false },
        "openai_oauth": { "has_api_key": false },
        "glm": { "has_api_key": true },
        "openrouter": { "has_api_key": false },
        "custom": { "has_api_key": false },
        "ollama": { "has_api_key": false },
      },
      "followup_behavior": "steer",
      "prompt_source": "builtin_moonbit_guide",
      "custom_prompt": "",
    })
    // The status never carries the key; the store carries it trimmed, in its
    // own slot rather than DeepSeek's.
    assert_false(status.to_json().stringify().contains("glm-secret"))
    let reloaded = load_engine_settings(manager.runtime_dir)
    assert_true(reloaded.provider is Glm)
    assert_true(reloaded.provider_config(Glm).api_key is Some("glm-secret"))
    assert_true(reloaded.provider_config(Deepseek).api_key is None)
  })
}

///|
async test "the GLM env fallback reads as a usable key" {
  with_settings_dir((_dir, manager) => {
    // The engine resolves GLM when no key is stored; the status must agree,
    // or the frontend blocks Send on an endpoint that runs fine.
    @sys.set_env_var("GLM", "glm-env")
    defer @sys.unset_env_var("GLM")
    json_inspect(settings_status(manager), content={
      "revision": 0,
      "provider": "deepseek",
      "providers": {
        "deepseek": { "has_api_key": false },
        "moonbit365": { "has_api_key": false },
        "openai_oauth": { "has_api_key": false },
        "glm": { "has_api_key": true },
        "openrouter": { "has_api_key": false },
        "custom": { "has_api_key": false },
        "ollama": { "has_api_key": false },
      },
      "followup_behavior": "steer",
      "prompt_source": "builtin_moonbit_guide",
      "custom_prompt": "",
    })
  })
}

///|
async test "MoonBit 365 proxy resolves account session and rejects manual keys" {
  with_settings_dir((dir, base_manager) => {
    let session : Ref[ProxyAccount?] = Ref(None)
    let manager = new_engine_manager(
      "openseek",
      runtime_dir=dir,
      workspaces=base_manager.workspaces,
      account_session=() => session.val,
    )
    let signed_out = update_settings(manager, {
      provider: Some("moonbit365"),
      providers: None,
    })
    assert_eq(signed_out.provider, "moonbit365")
    assert_eq(
      signed_out.providers.get("moonbit365").map(p => p.has_api_key),
      Some(false),
    )
    let rejected_key = try {
      ignore(
        update_settings(manager, {
          provider: None,
          providers: Some({
            "moonbit365": { api_url: None, api_key: Some("sk-nope"), },
          }),
        }),
      )
      false
    } catch {
      EngineError(_) => true
      _ => false
    }
    assert_true(rejected_key)
    let missing_signin = try {
      ignore(
        resolved_endpoint(
          load_engine_settings(manager.runtime_dir),
          account_session=manager.account_session,
        ),
      )
      false
    } catch {
      EngineError(msg) => msg.contains("Sign in")
      _ => false
    }
    assert_true(missing_signin)
    session.val = Some({
      server_url: "https://moonbit365.com/",
      token: "ts_session_tok",
    })
    let signed_in = settings_status(manager)
    assert_eq(
      signed_in.providers.get("moonbit365").map(p => p.has_api_key),
      Some(true),
    )
    assert_eq(
      signed_in.providers.get("moonbit365").bind(p => p.api_url),
      Some("https://moonbit365.com/v1/deepseek/chat/completions"),
    )
    let endpoint = resolved_endpoint(
      load_engine_settings(manager.runtime_dir),
      account_session=manager.account_session,
    )
    assert_eq(endpoint.api_key, "ts_session_tok")
    assert_eq(
      endpoint.api_url,
      Some("https://moonbit365.com/v1/deepseek/chat/completions"),
    )
    assert_eq(
      endpoint.web_search_url,
      Some("https://moonbit365.com/v1/deepseek/tools/search"),
    )
    let workspace = attach_run_workspace(manager.workspaces, dir)
    let flash_run = run_config(manager, {
      system_prompt: None,
      images: [],
      task: "hello",
      submission_id: None,
      model: Some("deepseek-flash"),
      thinking: None,
      reasoning_effort: None,
      approval: None,
      max_steps: None,
      session: "s-moonbit365-flash",
      workspace: Some(workspace),
    })
    assert_true(flash_run.supports_images())
    let pro_run = run_config(manager, {
      system_prompt: None,
      images: [],
      task: "hello",
      submission_id: None,
      model: Some("deepseek-v4-pro"),
      thinking: None,
      reasoning_effort: None,
      approval: None,
      max_steps: None,
      session: "s-moonbit365-pro",
      workspace: Some(workspace),
    })
    assert_false(pro_run.supports_images())
  })
}

///|
async test "a custom provider without a URL refuses to start" {
  with_settings_dir((_dir, manager) => {
    let _ = update_settings(manager, {
      provider: Some("custom"),
      providers: None,
    })
    let refused = try
      run_config(manager, {
        system_prompt: None,
        images: [],
        task: "hello",
        submission_id: None,
        model: None,
        thinking: None,
        reasoning_effort: None,
        approval: None,
        max_steps: None,
        session: "s-settings-missing-url",
        workspace: None,
      })
    catch {
      EngineError(message) => message
      _ => ""
    } noraise {
      _ => ""
    }
    assert_true(refused.contains("custom endpoint URL is required"))
  })
}

///|
async test "pattern repair uses provider credentials and leaves run options to argv" {
  with_settings_dir((_dir, manager) => {
    let _ = update_settings(manager, {
      provider: Some("custom"),
      providers: Some({
        "custom": {
          api_url: Some("https://proxy.example/chat/completions"),
          api_key: Some("repair-key"),
        },
      }),
    })
    let previous = [
      "OPENSEEK_MODEL",
      "OPENSEEK_THINKING",
      "OPENSEEK_REASONING_EFFORT",
      "OPENSEEK_MAX_STEPS",
      "OPENSEEK_CONTEXT_WINDOW",
      @deepseek.CustomApiKeyEnv,
    ].map(name => (name, @sys.get_env_var(name)))
    defer (for (name, value) in previous {
      match value {
        Some(value) => @sys.set_env_var(name, value)
        None => @sys.unset_env_var(name)
      }
    })
    @sys.set_env_var("OPENSEEK_MODEL", "deepseek-v4-pro")
    @sys.set_env_var("OPENSEEK_THINKING", "no")
    @sys.set_env_var("OPENSEEK_REASONING_EFFORT", "ultra")
    @sys.set_env_var("OPENSEEK_MAX_STEPS", "4")
    @sys.set_env_var("OPENSEEK_CONTEXT_WINDOW", "4096")
    @sys.set_env_var(@deepseek.CustomApiKeyEnv, "ambient-custom-key")
    let env = pattern_repair_environment(manager, model="glm-5.3")
    match env {
      Ready(env) => {
        assert_eq(env.get("GLM"), Some("repair-key"))
        assert_eq(env.get(@deepseek.CustomApiKeyEnv), None)
        assert_eq(
          env.get("OPENSEEK_API_URL"),
          Some("https://proxy.example/chat/completions"),
        )
        assert_eq(env.get("OPENSEEK_MODEL"), None)
        assert_eq(env.get("OPENSEEK_THINKING"), None)
        assert_eq(env.get("OPENSEEK_REASONING_EFFORT"), None)
        assert_eq(env.get("OPENSEEK_MAX_STEPS"), None)
        // A built-in model keeps the engine's table: a window the parent
        // shell exported must not leak into its run.
        assert_eq(env.get("OPENSEEK_CONTEXT_WINDOW"), None)
      }
      _ => ()
    }
  })
}

///|
/// A user entry's own window reaches the child a short-lived host operation
/// spawns, so a repair run plans against the same window as the run that asked
/// for it — not the engine's fallback for a model it does not ship.
async test "pattern repair carries a user entry's context window" {
  with_settings_dir((_dir, manager) => {
    let _ = update_settings(
      manager,
      {
        provider: Some("custom"),
        providers: Some({
          "custom": {
            api_url: Some("https://proxy.example/chat/completions"),
            api_key: Some("repair-key"),
          },
        }),
      },
      models=[
        { id: "gemini-4-hydrogen", label: None, context_window: 131_072, },
      ],
    )
    let env = pattern_repair_environment(manager, model="gemini-4-hydrogen")
    match env {
      Ready(env) => {
        assert_eq(env.get("OPENSEEK_CONTEXT_WINDOW"), Some("131072"))
        assert_eq(env.get(@deepseek.CustomApiKeyEnv), Some("repair-key"))
      }
      _ => fail("expected a ready pattern-repair environment")
    }
  })
}

///|
async test "update_settings rejects stale expected_revision without writing" {
  with_settings_dir((_dir, manager) => {
    let first = update_settings(
      manager,
      {
        provider: Some("custom"),
        providers: Some({
          "custom": {
            api_url: Some("https://a.example/v1"),
            api_key: Some("sk-a"),
          },
        }),
      },
      expected_revision=0,
    )
    assert_eq(first.revision, 1)
    let conflict = try {
      ignore(
        update_settings(
          manager,
          {
            provider: None,
            providers: Some({
              "custom": { api_url: None, api_key: Some("sk-stale"), },
            }),
          },
          expected_revision=0,
        ),
      )
      None
    } catch {
      EngineError(message) => Some(message)
      error => raise error
    }
    assert_true(conflict is Some(_))
    assert_eq(settings_status(manager).revision, 1)
    assert_eq(
      load_engine_settings(manager.runtime_dir).provider_config(Custom).api_key,
      Some("sk-a"),
    )
    let second = update_settings(
      manager,
      {
        provider: None,
        providers: Some({ "custom": { api_url: None, api_key: Some("sk-b"), } }),
      },
      expected_revision=1,
    )
    assert_eq(second.revision, 2)
    assert_eq(
      load_engine_settings(manager.runtime_dir).provider_config(Custom).api_key,
      Some("sk-b"),
    )
  })
}
