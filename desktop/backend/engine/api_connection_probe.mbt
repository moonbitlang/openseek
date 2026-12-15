///|
const ApiConnectionProbeTimeoutMs : Int32 = 15_000

///|
priv struct ProbeTarget {
  settings : EngineSettings
  endpoint : ResolvedEndpoint
}

///|
async fn read_api_connection_probe_target(
  manager : EngineManager,
  payload : @protocol.ApiConnectionProbePayload,
) -> ProbeTarget {
  manager.settings_lock.acquire()
  defer manager.settings_lock.release()
  guard payload.revision == manager.settings_revision else {
    raise EngineError("Settings changed. Try the connection test again.")
  }
  let settings = load_engine_settings(manager.runtime_dir)
  let endpoint = resolved_endpoint(
    settings,
    runtime_dir=manager.runtime_dir,
    account_session=manager.account_session,
  )
  { settings, endpoint, }
}

///|
async fn build_api_connection_probe_client(
  target : ProbeTarget,
  payload : @protocol.ApiConnectionProbePayload,
) -> @client.Client {
  let { settings, endpoint, } = target
  if endpoint.openai_oauth_store_path is Some(store_path) {
    let cached = @openai_oauth.load_cached_models(path=store_path) catch {
      _ => []
    }
    let models = if cached.is_empty() {
      @openai_oauth.fetch_models(path=store_path) catch {
        err =>
          raise EngineError(
            "Could not load OpenAI models before testing: \{err}",
          )
      }
    } else {
      cached
    }
    let slug = match payload.model {
      Some(id) if !id.is_blank() => id.trim().to_owned()
      _ =>
        match @openai_oauth.default_model_slug(models) {
          Some(slug) => slug
          None =>
            raise EngineError(
              "No OpenAI models are available for this account.",
            )
        }
    }
    let model_info = @openai_oauth.find_model(models, slug)
    let context_window = model_info
      .bind(m => m.context_window)
      .unwrap_or(400_000)
    let supports_images = model_info.map(m => m.supports_images)
    return Client(
      auth=OpenAIOAuth(
        store_path~,
        config=@openai_oauth.Config::default(),
        supports_images~,
      ),
      model=Custom(slug, context_window~),
      retry_attempts=1,
    )
  }
  let model = match payload.model {
    None =>
      match settings.provider {
        Ollama =>
          match settings.models {
            [first, ..] =>
              @deepseek.Custom(first.id, context_window=first.context_window)
            [] =>
              raise EngineError(
                "Add an Ollama model in Settings before testing the connection.",
              )
          }
        _ => @deepseek.Model::parse(settings.provider.default_model())
      }
    Some(id) => {
      guard settings.provider is (Custom | Ollama) &&
        find_custom_model(settings.models, id) is Some(entry) else {
        raise EngineError(
          "Model \{id} is no longer saved. Add it again to test the connection.",
        )
      }
      if settings.provider is Ollama {
        // Ollama model names are opaque, including names this build also
        // ships as built-in tiers.
        Custom(id, context_window=entry.context_window)
      } else {
        @deepseek.Model::parse(id) catch {
          _ =>
            raise EngineError(
              "Model \{id} has no name to test. Add it again to test the connection.",
            )
        }
      }
    }
  }
  Client(
    api_key=endpoint.api_key,
    api_url?=endpoint.api_url,
    model~,
    retry_attempts=1,
  )
}

///|
async fn resolve_api_connection_probe(
  manager : EngineManager,
  payload : @protocol.ApiConnectionProbePayload,
) -> @client.Client {
  let target = read_api_connection_probe_target(manager, payload)
  build_api_connection_probe_client(target, payload)
}

///|
const GenericProbeErrorMessage : String = "Could not read a streamed reply. Check the endpoint, API key, and model."

///|
fn extract_json_error_message(body : String) -> String? {
  let parsed = @json.parse(body) catch { _ => return None }
  let raw_msg = match parsed {
    { "error": { "message": String(msg), .. }, .. } => msg
    { "error": String(msg), .. } => msg
    { "message": String(msg), .. } => msg
    _ => return None
  }
  let cleaned = raw_msg
    .replace_all(old="\r", new=" ")
    .replace_all(old="\n", new=" ")
    .trim()
    .to_owned()
  if cleaned.is_empty() {
    None
  } else if cleaned.length() > 200 {
    Some("\{cleaned[:200]}…")
  } else {
    Some(cleaned)
  }
}

///|
fn format_http_probe_error(status : Int32, body : String) -> String {
  let detail = extract_json_error_message(body).unwrap_or(
    GenericProbeErrorMessage,
  )
  "HTTP \{status}: \{detail}"
}

///|
fn log_probe_failure(detail : String) -> Unit {
  if @xlog.warn() is Some(event) {
    event
    ..write_object_begin()
    ..write_object_field("event", "api_connection_probe_failed")
    ..write_object_field("error", detail)
    .write_object_end()
  }
}

///|
/// Verify one streamed text reply using the selected provider's saved route.
pub async fn test_api_connection(
  manager : EngineManager,
  payload : @protocol.ApiConnectionProbePayload,
) -> @protocol.ApiConnectionProbeReply {
  let target = read_api_connection_probe_target(manager, payload) catch {
    EngineError(message) => return { error: Some(message), }
    error => raise error
  }
  let response = @async.with_timeout(ApiConnectionProbeTimeoutMs, () => {
    let client = build_api_connection_probe_client(target, payload)
    let messages : Array[@deepseek.ChatMessage] = [
      ChatMessage(User, content=[Text("Reply with OK.")]),
    ]
    let stream = @client.StreamHandler(on_content_delta=_ => ())
    client.chat(messages, stream~)
  }) catch {
    EngineError(message) => return { error: Some(message), }
    @openai_oauth.OAuthError(message)
    | @openai_oauth.OAuthTransientError(message) => {
      log_probe_failure(message)
      return { error: Some(message), }
    }
    @async.TimeoutError =>
      return { error: Some("The connection test timed out."), }
    @client.HttpError(status~, body~, detail~) => {
      log_probe_failure(detail)
      return { error: Some(format_http_probe_error(status, body)), }
    }
    error if @async.is_being_cancelled() => raise error
    error => {
      log_probe_failure("\{error}")
      return { error: Some(GenericProbeErrorMessage), }
    }
  }
  {
    error: if response.content.is_blank() {
      Some("The model returned no text.")
    } else {
      None
    },
  }
}

///|
async test "per-model connection probe resolves saved custom models and refuses unknown ids" {
  with_settings_dir((_dir, manager) => {
    let _ = update_settings(
      manager,
      {
        provider: Some("custom"),
        providers: Some({
          "custom": {
            api_url: Some("https://gateway.example/v1"),
            api_key: Some("sk-custom"),
          },
        }),
      },
      models=[
        {
          id: "gateway-chat",
          label: None,
          context_window: @protocol.DefaultCustomModelContextWindow,
        },
      ],
    )
    let payload : (String?) -> @protocol.ApiConnectionProbePayload = model => {
      revision: manager.settings_revision,
      model,
    }
    let probed = resolve_api_connection_probe(
      manager,
      payload(Some("gateway-chat")),
    )
    assert_eq(
      probed.model,
      Custom(
        "gateway-chat",
        context_window=@protocol.DefaultCustomModelContextWindow,
      ),
    )
    assert_eq(probed.api_url, "https://gateway.example/v1/chat/completions")
    let provider_default = resolve_api_connection_probe(manager, payload(None))
    assert_eq(
      provider_default.api_url,
      "https://gateway.example/v1/chat/completions",
    )
    let refusal = try {
      ignore(resolve_api_connection_probe(manager, payload(Some("gone"))))
      ""
    } catch {
      EngineError(message) => message
      _ => "unexpected error"
    }
    assert_eq(
      refusal, "Model gone is no longer saved. Add it again to test the connection.",
    )
  })
}

///|
test "format_http_probe_error formats OpenAI-style JSON errors and falls back for non-JSON" {
  assert_eq(
    format_http_probe_error(
      403, "{\"error\":{\"message\":\"DeepSeek proxy access is not enabled for this account\",\"type\":\"permission_error\",\"code\":\"access_denied\"}}",
    ),
    "HTTP 403: DeepSeek proxy access is not enabled for this account",
  )
  assert_eq(
    format_http_probe_error(503, "{\"error\":\"proxy_unavailable\"}"),
    "HTTP 503: proxy_unavailable",
  )
  assert_eq(
    format_http_probe_error(502, "<html>Bad Gateway</html>"),
    "HTTP 502: Could not read a streamed reply. Check the endpoint, API key, and model.",
  )
}
