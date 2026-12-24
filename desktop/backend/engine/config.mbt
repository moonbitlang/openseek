// Turning a `start` payload into the validated configuration a serve engine
// is spawned with.

///|
const DefaultModel = "deepseek-flash"

///|
const DefaultMaxSteps = 1000

///|
/// Sent as the API key when a custom endpoint has no stored key: the
/// engine refuses to start with an empty key, so this preserves the request
/// shape for endpoints that need no credential (e.g. a local Ollama or
/// LM Studio server).
const PlaceholderApiKey = "unused"

///|
priv struct RunConfig {
  content : @wire.Content
  api_key : String
  // The environment variable that carries `api_key` to the engine; see
  // `key_env_for`.
  key_env : String
  // Custom chat-completions endpoint; None means the engine's built-in
  // default for the model's provider.
  api_url : String?
  // Explicit web-search endpoint (e.g. MoonBit 365's `/v1/deepseek/tools/search`);
  // None leaves the engine's built-in official/custom gate in charge.
  web_search_url : String?
  // True only when the selected provider is MoonBit 365; gates
  // OPENSEEK_TELEMETRY_HEADERS so BYOK providers never receive local session
  // identifiers.
  telemetry_headers : Bool
  // Locked credential store path when running against OpenAI (ChatGPT OAuth);
  // None for API-key providers.
  openai_oauth_store_path : String?
  // Whether the selected OpenAI OAuth live model advertises image input.
  openai_supports_images : Bool
  model : String
  // The window the run plans against when the model is a saved custom entry;
  // None leaves the engine's built-in table in charge.
  context_window : Int32?
  thinking : @protocol.Thinking
  // Model-native OpenAI OAuth reasoning effort (e.g. "low", "medium", "high",
  // "xhigh", "max", "ultra"). None for API-key providers.
  reasoning_effort : String?
  // Complete base system prompt used only when creating a new session.
  system_prompt : String?
  // Who answers the engine's permission questions: its `--approval`.
  approval : @protocol.OpenSeekApproval
  max_steps : Int32
  engine : String
  cwd : @pathx.Path?
  session : String
  session_root : @pathx.Absolute?
  // The user's MCP server configuration as the host found it; None when
  // there is no file.
  mcp_config : McpConfig?
}

///|
/// A typed request value outranks the inherited process setting. Older clients
/// omit the field and retain the CLI-compatible environment/default behavior.
fn RunConfig::configured_thinking(
  value : @protocol.Thinking?,
) -> @protocol.Thinking raise EngineError {
  if value is Some(thinking) {
    return thinking
  }
  if @env.get("OPENSEEK_THINKING") is Some(value) {
    guard @protocol.Thinking::parse(value) is Some(thinking) else {
      raise EngineError("OPENSEEK_THINKING must be one of no, high, or max")
    }
    return thinking
  }
  ThinkingHigh
}

///|
/// Resolve the OpenAI OAuth reasoning effort for one run: an explicit request
/// value wins over an inherited `OPENSEEK_REASONING_EFFORT`, validated against
/// the live model's advertised `supported_reasoning_levels`, falling back to
/// the model's `default_reasoning_level` (or first supported level).
fn resolve_openai_reasoning_effort(
  requested : String?,
  model_info : @openai_oauth.ModelInfo?,
) -> String? {
  let candidate : String? = match requested {
    Some(value) if !value.is_blank() => Some(value.trim().to_lower().to_owned())
    _ =>
      match @env.get("OPENSEEK_REASONING_EFFORT") {
        Some(value) if !value.is_blank() =>
          Some(value.trim().to_lower().to_owned())
        _ => None
      }
  }
  match model_info {
    Some(info) => {
      let supported = info.supported_reasoning_levels
      if supported.is_empty() {
        return None
      }
      match candidate {
        Some(effort) if supported.contains(effort) => Some(effort)
        _ =>
          if info.default_reasoning_level is Some(def) &&
            !def.is_blank() &&
            supported.contains(def) {
            Some(def)
          } else {
            Some(supported[0])
          }
      }
    }
    None => candidate
  }
}

///|
fn configured_api_key(
  stored_key? : String,
  api_url? : String,
  env_key? : String,
  missing~ : String = "an API key is required; add it in Settings",
) -> String raise EngineError {
  if stored_key is Some(value) {
    return value
  }
  if api_url is Some(_) {
    return PlaceholderApiKey
  }
  if env_key is Some(value) {
    return value
  }
  raise EngineError(missing)
}

///|
/// The context window a saved custom model entry specifies, or `None` when
/// the engine's built-in table should decide.
fn configured_context_window(
  settings : EngineSettings,
  model : String,
) -> Int32? {
  match settings.provider {
    Custom =>
      find_custom_model(settings.models, model).map(e => e.context_window)
    _ => None
  }
}

///|
/// Set the run's API key variable and optional context window in a child
/// environment, clearing ambient custom overrides so they cannot leak into
/// built-in runs.
fn apply_model_env(
  env : Map[String, String],
  key_env~ : String,
  api_key~ : String,
  context_window~ : Int32?,
) -> Unit {
  env[key_env] = api_key
  if key_env != @deepseek.CustomApiKeyEnv {
    env.remove(@deepseek.CustomApiKeyEnv)
  }
  match context_window {
    Some(window) => env["OPENSEEK_CONTEXT_WINDOW"] = window.to_string()
    None => env.remove("OPENSEEK_CONTEXT_WINDOW")
  }
}

///|
/// The model runs fall back to when neither the request nor `OPENSEEK_MODEL`
/// names one: each official provider's flagship, and DeepSeek's for a custom
/// endpoint (any wire name works there, but the engine still needs one).
fn ApiProvider::default_model(self : ApiProvider) -> String {
  match self {
    Glm => "glm-5.3"
    OpenAIOAuth => ""
    Deepseek | MoonBit365 | OpenRouter | Custom => DefaultModel
  }
}

///|
/// The environment variable the engine resolves for one model wire name.
fn model_key_env(model : String) -> String {
  match parse_model_opt(model) {
    Some(parsed) => parsed.api_key_env()
    None => @deepseek.CustomApiKeyEnv
  }
}

///|
/// The environment variable that carries the run's API key to the engine.
/// The engine resolves its chat key from a provider-specific variable chosen
/// by the model: `DEEPSEEK`, `KIMI`, or `GLM` for built-in models. Official
/// providers reject a model from another provider before a child process can
/// inherit that model's ambient credential. A custom endpoint's key instead
/// follows the model's variable, or the engine would never find it; the
/// desktop stores the model as an opaque string, so that routing mirrors the
/// engine's wire-name prefixes.
fn key_env_for(
  provider : ApiProvider,
  model : String,
) -> String raise EngineError {
  let model_key = model_key_env(model)
  match provider {
    Deepseek | MoonBit365 => {
      guard model_key == "DEEPSEEK" else {
        raise EngineError(
          "model \{model} does not belong to the configured DeepSeek provider",
        )
      }
      "DEEPSEEK"
    }
    Glm => {
      guard model_key == "GLM" else {
        raise EngineError(
          "model \{model} does not belong to the configured GLM provider",
        )
      }
      "GLM"
    }
    OpenRouter | Custom => model_key
    OpenAIOAuth => {
      guard !model.is_blank() else { raise EngineError("a model needs a name") }
      match
        (@deepseek.Model::parse(model) catch {
          _ => Custom(model, context_window=400_000)
        }) {
        Deepseek(_) | Kimi(_) | Glm(_) =>
          raise EngineError(
            "model \{model} does not belong to the configured OpenAI provider",
          )
        Custom(_, ..) => ""
      }
    }
  }
}

///|
fn configured_max_steps(value : Int32?) -> Int32 raise EngineError {
  let parsed = if value is Some(value) {
    value
  } else if @env.get("OPENSEEK_MAX_STEPS") is Some(text) {
    @string.parse_int(text) catch {
      _ => raise EngineError("OPENSEEK_MAX_STEPS must be a positive integer")
    }
  } else {
    DefaultMaxSteps
  }
  guard parsed > 0 else {
    raise EngineError("max_steps must be a positive integer")
  }
  parsed
}

///|
async fn run_config(
  manager : EngineManager,
  payload : @protocol.StartPayload,
  mcp_config? : McpConfig,
) -> RunConfig {
  let task = payload.task.trim().to_owned()
  let content = prompt_content(task, payload.images)
  guard !task.is_empty() || !payload.images.is_empty() else {
    raise EngineError("task must not be empty")
  }
  let session = payload.session.trim().to_owned()
  guard !session.is_empty() else {
    raise EngineError("session id must not be empty")
  }
  let config = serve_config(
    task,
    manager,
    model?=payload.model,
    thinking?=payload.thinking,
    reasoning_effort?=payload.reasoning_effort,
    system_prompt?=payload.system_prompt,
    approval?=payload.approval,
    max_steps?=payload.max_steps,
    session~,
    workspace=payload.workspace,
    mcp_config?,
  )
  if !payload.images.is_empty() && !config.supports_images() {
    raise EngineError("this model's endpoint does not accept images")
  }
  { ..config, content, }
}

///|
/// Restore a session's engine without submitting a prompt. The task is not
/// part of the engine fingerprint and is never sent for these commands.
async fn session_command_config(
  manager : EngineManager,
  settings : @protocol.SessionCommandSettings,
  mcp_config? : McpConfig,
) -> RunConfig {
  let session = settings.session.trim().to_owned()
  guard !session.is_empty() else {
    raise EngineError("session id must not be empty")
  }
  serve_config(
    "",
    manager,
    model?=settings.model,
    thinking?=settings.thinking,
    reasoning_effort?=settings.reasoning_effort,
    system_prompt?=settings.system_prompt,
    approval?=settings.approval,
    max_steps?=settings.max_steps,
    session~,
    workspace=settings.workspace,
    mcp_config?,
  )
}

///|
/// The validated configuration shared by every op that can spawn a serve
/// engine. The endpoint (provider, key, URL) comes from the host-owned
/// settings store, never from the request — a client carries no credentials
/// (docs/protocols/remote-protocol.md).
///
/// `mcp_config` is what the caller read from the user's MCP file. It is a
/// parameter because this function runs under the workspace lifecycle lock,
/// and a file read does not belong there: callers read first, then lock.
async fn serve_config(
  task : String,
  manager : EngineManager,
  model? : String,
  thinking? : @protocol.Thinking,
  reasoning_effort? : String,
  system_prompt? : String,
  approval? : @protocol.OpenSeekApproval,
  max_steps? : Int32,
  session~ : String,
  workspace~ : String,
  mcp_config? : McpConfig,
) -> RunConfig {
  let engine = manager.engine
  let settings = manager.settings_snapshot()
  let endpoint = resolved_endpoint(
    settings,
    runtime_dir=manager.runtime_dir,
    account_session=manager.account_session,
  )
  let scope = @session_store.Scope::for_workspace(
    workspace,
    workspaces=manager.workspaces,
  )
  let (model, context_window, openai_supports_images, resolved_reasoning_effort) : (
    String,
    Int32?,
    Bool,
    String?,
  ) = match endpoint.openai_oauth_store_path {
    Some(store_path) => {
      let cached = @openai_oauth.load_cached_models(path=store_path) catch {
        _ => []
      }
      let resolved_model = match model {
        Some(m) if !m.is_blank() => m.trim().to_owned()
        _ => {
          let env_model : String? = match @env.get("OPENSEEK_MODEL") {
            Some(m) if !m.is_blank() => {
              let trimmed = m.trim().to_owned()
              match
                (@deepseek.Model::parse(trimmed) catch {
                  _ => Custom(trimmed, context_window=400_000)
                }) {
                Deepseek(_) | Kimi(_) | Glm(_) => None
                Custom(_, ..) => Some(trimmed)
              }
            }
            _ => None
          }
          match env_model {
            Some(slug) => slug
            None =>
              match @openai_oauth.default_model_slug(cached) {
                Some(slug) => slug
                None =>
                  raise EngineError(
                    "No OpenAI models are loaded yet; open Settings to sign in or retry",
                  )
              }
          }
        }
      }
      let info = @openai_oauth.find_model(cached, resolved_model)
      (
        resolved_model,
        info.bind(m => m.context_window),
        info.map(m => m.supports_images).unwrap_or(false),
        resolve_openai_reasoning_effort(reasoning_effort, info),
      )
    }
    None => {
      let resolved_model = match model {
        Some(model) => model
        // The engine takes its model from OPENSEEK_MODEL (DEEPSEEK_MODEL is
        // deliberately ignored — see `serve_engine_env`), so the host's
        // fallback must read the same variable.
        None =>
          @env.get("OPENSEEK_MODEL").unwrap_or(
            settings.provider.default_model(),
          )
      }
      (
        resolved_model,
        configured_context_window(settings, resolved_model),
        false,
        None,
      )
    }
  }
  {
    content: Content([Text(task)]),
    api_key: endpoint.api_key,
    key_env: key_env_for(settings.provider, model),
    api_url: endpoint.api_url,
    web_search_url: endpoint.web_search_url,
    telemetry_headers: settings.provider is MoonBit365,
    openai_oauth_store_path: endpoint.openai_oauth_store_path,
    openai_supports_images,
    model,
    context_window,
    thinking: RunConfig::configured_thinking(thinking),
    reasoning_effort: resolved_reasoning_effort,
    system_prompt,
    // Absent is ask: what every request meant before the field existed.
    approval: approval.unwrap_or(ApprovalAsk),
    max_steps: configured_max_steps(max_steps),
    engine,
    // Both standalone folders and worktrees require explicit recovery
    // when the bound directory disappears.
    cwd: Some(
      if scope.standalone {
        scope.ensure_conversation(session).to_path()
      } else {
        @worktree.run_dir(scope.workspace, session).to_path()
      },
    ),
    session,
    session_root: Some(scope.root),
    mcp_config,
  }
}

///|
/// Everything that pins a serve process to a config: a prompt whose
/// fingerprint differs (model change, new session, …) must replace the
/// process. The task is deliberately excluded — prompts vary per turn.
fn engine_fingerprint(config : RunConfig) -> String {
  [
    config.engine,
    config.api_key,
    // The variable the key travels in is provider identity: the same key
    // under a different variable is a different endpoint configuration.
    config.key_env,
    config.api_url.unwrap_or(""),
    config.web_search_url.unwrap_or(""),
    config.telemetry_headers.to_string(),
    config.openai_oauth_store_path.unwrap_or(""),
    config.openai_supports_images.to_string(),
    config.model,
    config.context_window.map(w => w.to_string()).unwrap_or(""),
    config.thinking.wire(),
    config.reasoning_effort.unwrap_or(""),
    // `--approval` is fixed for the process's lifetime.
    config.approval.wire(),
    config.max_steps.to_string(),
    config.cwd.map(cwd => cwd.to_string()).unwrap_or(""),
    config.session,
    config.session_root.map(root => root.to_string()).unwrap_or(""),
    // MCP servers are connected once, when the engine starts, so an edited
    // configuration takes a new process to apply.
    mcp_config_fingerprint(config.mcp_config),
  ].join("\u{0}")
}

///|
fn prompt_content(
  text : String,
  images : Array[String],
) -> @wire.Content raise EngineError {
  let parts : Array[@wire.ContentPart] = [Text(text)]
  for url in images {
    let image = @wire.Image::from_data_url(url) catch {
      error => raise EngineError("Invalid image: \{@debug.Repr(error)}")
    }
    parts.push(Image(image))
  }
  Content(parts)
}

///|
fn RunConfig::supports_images(self : RunConfig) -> Bool {
  if self.openai_oauth_store_path is Some(_) {
    return self.openai_supports_images
  }
  match parse_model_opt(self.model) {
    Some(Custom(_)) => true
    _ =>
      self.model is ("deepseek-flash" | "deepseek-v4-flash") &&
      self.api_url != Some(OpenRouterChatCompletionsUrl)
  }
}
