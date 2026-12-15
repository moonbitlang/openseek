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
  // Whether the selected provider is the local Ollama preset. The engine
  // resolves the same model id as an opaque `Custom` name under this marker,
  // so a name that also happens to be a built-in tier keeps local semantics.
  ollama : Bool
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
    Custom | Ollama =>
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
    Deepseek | MoonBit365 | OpenRouter | Custom | Ollama => DefaultModel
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
    // Ollama model names are opaque: even a name this build also ships as a
    // built-in tier is just a local model id, so its key always travels in the
    // generic variable the Custom path uses.
    Ollama => @deepseek.CustomApiKeyEnv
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
    workspace?=payload.workspace,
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
    workspace?=settings.workspace,
    mcp_config?,
  )
}

///|
/// The validated configuration shared by every op that can spawn a serve
/// engine. The endpoint (provider, key, URL) comes from the host-owned
/// settings store, never from the request — a client carries no credentials
/// (docs/remote-protocol.md).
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
  workspace? : String,
  mcp_config? : McpConfig,
) -> RunConfig {
  let engine = manager.engine
  let settings = manager.settings_snapshot()
  let endpoint = resolved_endpoint(
    settings,
    runtime_dir=manager.runtime_dir,
    account_session=manager.account_session,
  )
  // A workspace run happens in the project directory itself, with the
  // session's durable record in the in-project store. Only registered
  // workspaces qualify — the registry, not the payload, decides which
  // directories a run may work in.
  let hinted : @pathx.Absolute? = if workspace is Some(path) {
    let absolute = @pathx.Absolute::parse_resource_path(path)
    match manager.workspaces.registered_dir(absolute) {
      Some(dir) => Some(dir)
      None => raise EngineError("\{path} is not a registered workspace")
    }
  } else {
    None
  }
  // Every run belongs to a workspace. The hint names one; a hint-less client
  // resuming an existing conversation recovers the workspace that already
  // owns the durable record, so one id can never fork into two histories.
  // With neither, there is nowhere to run — the client must attach a project
  // rather than have the host invent a directory.
  let dir = if hinted is Some(dir) {
    dir
  } else if @session_store.workspace_of(session, workspaces=manager.workspaces)
    is Some(dir) {
    dir
  } else {
    raise EngineError(
      "this conversation has no workspace; attach a project first",
    )
  }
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
          match (settings.provider, settings.models) {
            // Ollama serves an open catalog; the saved entries are the only
            // names the host knows are runnable.
            (Ollama, [first, ..]) => first.id
            (Ollama, []) =>
              raise EngineError(
                "add an Ollama model in Settings before starting a run",
              )
            _ =>
              @env.get("OPENSEEK_MODEL").unwrap_or(
                settings.provider.default_model(),
              )
          }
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
    ollama: settings.provider is Ollama,
    model,
    context_window,
    thinking: RunConfig::configured_thinking(thinking),
    reasoning_effort: resolved_reasoning_effort,
    system_prompt,
    // Absent is ask: what every request meant before the field existed.
    approval: approval.unwrap_or(ApprovalAsk),
    max_steps: configured_max_steps(max_steps),
    engine,
    // A run happens in the workspace directory itself, unless the session is
    // bound to one of its worktrees — then it works in that checkout, on
    // every turn and not only the binding one. A binding whose checkout
    // vanished refuses here rather than moving the agent into the main tree
    // behind the user's back.
    cwd: Some(@worktree.run_dir(dir, session).to_path()),
    session,
    session_root: Some(@workspaces.store_root(dir)),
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
    config.ollama.to_string(),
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
test "a different endpoint cannot reuse a live engine process" {
  let base : RunConfig = {
    system_prompt: None,
    content: Content([Text("t")]),
    api_key: "k",
    key_env: "DEEPSEEK",
    api_url: None,
    web_search_url: None,
    telemetry_headers: false,
    openai_oauth_store_path: None,
    openai_supports_images: false,
    ollama: false,
    model: "deepseek-v4-pro",
    context_window: None,
    thinking: ThinkingMax,
    reasoning_effort: None,
    approval: ApprovalAsk,
    max_steps: 1000,
    engine: "openseek",
    cwd: None,
    session: "s-fingerprint",
    session_root: None,
    mcp_config: None,
  }
  let custom = {
    ..base,
    api_url: Some("https://proxy.example/chat/completions"),
  }
  assert_true(engine_fingerprint(base) != engine_fingerprint(custom))
  assert_true(
    engine_fingerprint(custom) !=
    engine_fingerprint({
      ..custom,
      web_search_url: Some("https://proxy.example/tools/search"),
    }),
  )
  assert_true(
    engine_fingerprint(base) !=
    engine_fingerprint({ ..base, thinking: ThinkingHigh, }),
  )
  assert_true(
    engine_fingerprint(base) !=
    engine_fingerprint({ ..base, openai_supports_images: true, }),
  )
  assert_true(
    (Ok(key_env_for(OpenAIOAuth, "deepseek-flash")) catch { err => Err(err) })
    is Err(_),
  )
  assert_eq(key_env_for(OpenAIOAuth, "gpt-6.2-sol"), "")
  // `--approval` is fixed when the process starts, so switching a
  // conversation to the reviewer takes a new one.
  assert_true(
    engine_fingerprint(base) !=
    engine_fingerprint({ ..base, approval: ApprovalReview, }),
  )
  // An edited MCP configuration needs a new process, and so does one that
  // appears, disappears, or stops being readable.
  let mcp : McpConfig = {
    path: @pathx.Path("/home/.openseek/mcp.json").resolve(),
    revision: McpConfigRevision::of_text("{\"mcpServers\": {}}"),
  }
  let configured = { ..base, mcp_config: Some(mcp), }
  assert_true(engine_fingerprint(base) != engine_fingerprint(configured))
  assert_true(
    engine_fingerprint(configured) !=
    engine_fingerprint({
      ..base,
      mcp_config: Some({
        ..mcp,
        revision: McpConfigRevision::of_text("{\"mcpServers\": {\"a\": {}}}"),
      }),
    }),
  )
  assert_true(
    engine_fingerprint(configured) !=
    engine_fingerprint({
      ..base,
      mcp_config: Some({ ..mcp, revision: ReadFailed("permission denied"), }),
    }),
  )
  assert_eq(
    engine_fingerprint(configured),
    engine_fingerprint({ ..base, mcp_config: Some({ ..mcp, }), }),
  )
  assert_eq(
    engine_fingerprint(base),
    engine_fingerprint({ ..base, content: Content([Text("u")]), }),
  )
  // cwd is part of the fingerprint: a session bound to a worktree can never
  // reuse a serve process rooted elsewhere (and vice versa).
  assert_true(
    engine_fingerprint(base) !=
    engine_fingerprint({ ..base, cwd: Some(Path("/w/.worktrees/x")), }),
  )
  // context_window is exported once as OPENSEEK_CONTEXT_WINDOW when the
  // process starts, so lowering or raising it must spawn a fresh process.
  assert_true(
    engine_fingerprint(base) !=
    engine_fingerprint({ ..base, context_window: Some(131_072), }),
  )
  assert_true(
    engine_fingerprint({ ..base, context_window: Some(1_000_000), }) !=
    engine_fingerprint({ ..base, context_window: Some(131_072), }),
  )
}

///|
test "configured endpoint uses its stored key or the placeholder" {
  assert_eq(
    configured_api_key(
      api_url="https://proxy.example/chat/completions",
      env_key="official-key",
    ),
    PlaceholderApiKey,
  )
  assert_eq(
    configured_api_key(
      stored_key="custom-key",
      api_url="https://proxy.example/chat/completions",
      env_key="official-key",
    ),
    "custom-key",
  )
}

///|
test "official endpoints still use their env fallback" {
  assert_eq(configured_api_key(env_key="official-key"), "official-key")
  let _ = configured_api_key(missing="DeepSeek API key is required") catch {
    EngineError(message) => {
      assert_true(message.contains("DeepSeek API key is required"))
      return
    }
  }
  fail("official endpoint accepted a missing key")
}

///|
/// The endpoint comes from the settings store, never the process
/// environment: an `OPENSEEK_API_URL` exported in the launching shell must
/// not redirect the official DeepSeek provider away from its built-in URL.
async test "run config ignores OPENSEEK_API_URL in favor of the settings" {
  ambient_env_test_lock.acquire()
  defer ambient_env_test_lock.release()
  let previous = @sys.get_env_var("OPENSEEK_API_URL")
  @sys.set_env_var("OPENSEEK_API_URL", "https://env.example/chat/completions")
  defer (if previous is Some(value) {
    @sys.set_env_var("OPENSEEK_API_URL", value)
  } else {
    @sys.unset_env_var("OPENSEEK_API_URL")
  })
  // A run needs a workspace before the endpoint matters; attach one so this
  // test fails only for the reason it is named after.
  let root : @pathx.Path = Path(@fs.tmpdir(prefix="openseek-config-endpoint-"))
  defer @fs.remove(root.to_string(), recursive=true)
  let workspaces = @workspaces.Registry(home=root.join("home"))
  let workspace = attach_run_workspace(workspaces, root)
  let manager = new_engine_manager("openseek", runtime_dir=root, workspaces~)
  // The BYOK configuration: the official provider with its key.
  let _ = update_settings(manager, {
    provider: Some("deepseek"),
    providers: Some({
      "deepseek": { api_url: None, api_key: Some("sk-official"), },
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
    session: "s-default",
    workspace: Some(workspace),
  })
  assert_true(config.api_url is None)
  assert_eq(config.api_key, "sk-official")
  // A request without an approval choice keeps the person answering.
  assert_true(config.approval is ApprovalAsk)
  assert_true(config.system_prompt is None)
  let reviewed = run_config(manager, {
    system_prompt: Some("  Custom instructions\n中文\n"),
    images: [],
    task: "hello",
    submission_id: None,
    model: None,
    thinking: None,
    reasoning_effort: None,
    approval: Some(ApprovalReview),
    max_steps: None,
    session: "s-default",
    workspace: Some(workspace),
  })
  assert_true(reviewed.approval is ApprovalReview)
  assert_eq(reviewed.system_prompt, Some("  Custom instructions\n中文\n"))
}

///|
async test "run config rejects a blank session" {
  let manager = new_engine_manager("openseek")
  for session in ["", "   "] {
    let detail = try {
      ignore(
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
          session,
          workspace: None,
        }),
      )
      "no error"
    } catch {
      EngineError(detail) => detail
      error => "\{error}"
    }
    assert_true(detail.contains("session id must not be empty"))
  }
}

///|
async test "host chooses durable placement from workspace state" {
  ambient_env_test_lock.acquire()
  defer ambient_env_test_lock.release()
  // BYOK: the default provider needs a key. Set one here so placement — not
  // endpoint resolution — is what this test can fail for, regardless of the
  // ambient environment.
  let previous_key = @sys.get_env_var("DEEPSEEK")
  @sys.set_env_var("DEEPSEEK", "sk-placement-test")
  defer (if previous_key is Some(value) {
    @sys.set_env_var("DEEPSEEK", value)
  } else {
    @sys.unset_env_var("DEEPSEEK")
  })
  // The registry canonicalizes workspace paths, so build the fixture from
  // the tmpdir's physical spelling (`/tmp` is a symlink on macOS).
  let dir = @fs.realpath(@fs.tmpdir(prefix="openseek-config-workspace-"))
  defer @fs.remove(dir, recursive=true)
  let home = "\{dir}/home"
  let global_root = "\{home}/.openseek"
  let workspace = "\{dir}/workspace"
  let workspace_resource = @pathx.Path(workspace).resolve().resource_path()
  let workspaces = @workspaces.Registry(home=Path(home))
  @fsx.ensure_dir(Path(global_root))
  @fsx.ensure_dir(Path("\{workspace}/.openseek/sessions/s-workspace"))
  @fs.write_text(
    "\{global_root}/workspaces.json",
    ({ "workspaces": [workspace] } : Json).stringify(),
    create_mode=CreateOrTruncate,
  )
  let manager = new_engine_manager("openseek", workspaces~)
  let config = run_config(manager, {
    system_prompt: None,
    images: [],
    task: "resume",
    submission_id: None,
    model: None,
    thinking: None,
    reasoning_effort: None,
    approval: None,
    max_steps: None,
    session: "s-workspace",
    workspace: None,
  })
  assert_eq(
    config.session_root.map(root => root.to_string()),
    Some("\{workspace}/.openseek"),
  )
  assert_eq(config.cwd.map(cwd => cwd.to_string()), Some(workspace))
  // A hint-less session that no attached workspace claims has nowhere to run.
  // The host refuses instead of inventing a directory and a store for it,
  // which is what would fork one id into two histories.
  let unclaimed = try {
    ignore(
      run_config(manager, {
        system_prompt: None,
        images: [],
        task: "fresh",
        submission_id: None,
        model: None,
        thinking: None,
        reasoning_effort: None,
        approval: None,
        max_steps: None,
        session: "s-unclaimed",
        workspace: None,
      }),
    )
    "no error"
  } catch {
    EngineError(detail) => detail
    error => "\{error}"
  }
  assert_true(unclaimed.contains("has no workspace"))
  let attached = run_config(manager, {
    system_prompt: None,
    images: [],
    task: "attached",
    submission_id: None,
    model: None,
    thinking: None,
    reasoning_effort: None,
    approval: None,
    max_steps: None,
    session: "s-attached",
    workspace: Some(workspace_resource),
  })
  assert_eq(
    attached.session_root.map(root => root.to_string()),
    Some("\{workspace}/.openseek"),
  )
  assert_eq(attached.cwd.map(cwd => cwd.to_string()), Some(workspace))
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
  // Ollama serves both vision and text models through the same endpoint, and
  // the server, not the host, knows which one a model name refers to.
  if self.ollama {
    return true
  }
  match parse_model_opt(self.model) {
    Some(Custom(_)) => true
    _ =>
      self.model is ("deepseek-flash" | "deepseek-v4-flash") &&
      self.api_url != Some(OpenRouterChatCompletionsUrl)
  }
}
