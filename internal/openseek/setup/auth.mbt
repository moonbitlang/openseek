///|
/// Resolved model, thinking mode, endpoint override, and authentication source
/// for running an OpenSeek agent turn or serve loop.
pub struct ResolvedChatRuntime {
  model : @deepseek.Model
  thinking : @deepseek.ThinkingMode
  reasoning_effort : String?
  api_url : String?
  api_key : String
  auth : @client.AuthSource?
  // The session-recorded provider marker for providers whose identity is not
  // recoverable from `auth` alone (`openai_oauth` has an `AuthSource`; `ollama`
  // uses a plain local endpoint).
  provider : String?
}

///|
const OpenAIOAuthFallbackContextWindow : Int32 = 400_000

///|
fn resolve_window(
  explicit : Int32?,
  from_catalog : Int32?,
  fallback : Int32,
) -> Int32 {
  match explicit {
    Some(window) => window
    None =>
      match from_catalog {
        Some(window) => window
        None => fallback
      }
  }
}

///|
fn raw_model_value(matches : @argparse.Matches) -> String? {
  match matches.values.get("model") {
    Some([raw, ..]) if !raw.is_blank() => Some(raw.trim().to_owned())
    _ => None
  }
}

///|
/// The context window a local model plans against: an explicit
/// `OPENSEEK_CONTEXT_WINDOW`, then the window recorded with a resumed session,
/// then the same 1M default `Model::parse` gives an unconfigured custom model.
fn ollama_context_window(recorded_window : Int32?) -> Int32 {
  match @options.context_window() {
    Some(window) => window
    None =>
      match recorded_window {
        Some(window) => window
        None => 1_000_000
      }
  }
}

///|
/// Resolve the model name for `--provider ollama`.
///
/// Ollama serves an open-ended catalog, so the name is never parsed as one of
/// the built-in families: `--model`/`OPENSEEK_MODEL` is used verbatim, and a
/// resumed session supplies its recorded name when no new one is given.
fn ollama_model_name(
  matches : @argparse.Matches,
  recorded : @store.SessionModel?,
) -> (String, Int32?) raise {
  let explicit = match matches.sources.get("model") {
    Some(Argv | Env) => raw_model_value(matches)
    _ => None
  }
  match explicit {
    Some(name) => (name, None)
    None =>
      match recorded {
        Some({ model: Custom(name, context_window~), .. }) =>
          (name, Some(context_window))
        _ =>
          fail(
            "a model is required for --provider ollama: pass --model <name> (see `ollama list`)",
          )
      }
  }
}

///|
/// Build the `SessionModel` record matching a resolved runtime.
pub fn ResolvedChatRuntime::session_model(
  self : ResolvedChatRuntime,
) -> @store.SessionModel {
  { model: self.model, thinking: self.thinking, provider: self.provider, }
}

///|
/// Resolve the active chat provider, credentials, and model for `run` / `serve`.
///
/// For API-key providers this preserves the existing behavior byte-for-byte.
/// For `openai-oauth`, credentials are validated against the local OAuth store
/// and models are never hardcoded: an explicit `--model` (or non-built-in
/// `OPENSEEK_MODEL`) is passed through as an opaque `Custom` model (enriching
/// its context window from the live cached catalog when available), and omitting
/// `--model` selects the first visible model from the live ChatGPT Codex catalog.
/// `--api-url` and ambient `OPENSEEK_API_URL` are never honored for `openai-oauth`
/// so ChatGPT OAuth Bearer tokens are never sent to arbitrary endpoints.
///
/// For `ollama`, the model name is opaque (a local server's catalog is open),
/// the endpoint defaults to `http://localhost:11434/v1/chat/completions`, and
/// no credential is required: a supplied one is forwarded for proxies that
/// require it, otherwise the client's placeholder keeps the request shape.
pub async fn resolve_chat_runtime(
  matches : @argparse.Matches,
  recorded : @store.SessionModel?,
) -> ResolvedChatRuntime {
  let explicit_api_key_override = matches.sources.get("api-url") is Some(Argv) ||
    matches.sources.get("api-key") is Some(Argv) ||
    (
      matches.sources.get("model") is Some(Argv) &&
      raw_model_value(matches)
      .map(@cli.is_builtin_non_openai_model)
      .unwrap_or(false)
    )
  let effective_provider : @cli.ChatProvider = if matches.sources.get(
      "provider",
    )
    is Some(Argv | Env) {
    @cli.resolve_chat_provider(matches)
  } else if !explicit_api_key_override &&
    recorded is Some({ provider: Some("openai_oauth"), .. }) {
    OpenAIOAuth
  } else if !explicit_api_key_override &&
    recorded is Some({ provider: Some("ollama"), .. }) {
    Ollama
  } else {
    @cli.resolve_chat_provider(matches)
  }
  match effective_provider {
    ApiKey => {
      let api_key_recorded : @store.SessionModel? = match recorded {
        Some(saved) if saved.provider == Some("openai_oauth") => None
        other => other
      }
      let (model, parsed_thinking, api_url) = session_agent_settings(
        matches, api_key_recorded,
      )
      let thinking = if recorded is Some(saved) &&
        !(matches.sources.get("thinking") is Some(Argv | Env)) {
        saved.thinking
      } else {
        parsed_thinking
      }
      if model is Custom(_, ..) && api_url is None {
        fail("an --api-url is required for custom model \{model}")
      }
      guard @cli.resolve_api_key(model, matches) is Some(api_key) else {
        fail("an API key is required for \{model}: pass --api-key")
      }
      {
        model,
        thinking,
        reasoning_effort: None,
        api_url,
        api_key,
        auth: None,
        provider: None,
      }
    }
    Ollama => {
      let (name, recorded_window) = ollama_model_name(matches, recorded)
      let model = @deepseek.Custom(
        name,
        context_window=ollama_context_window(recorded_window),
      )
      let thinking = if recorded is Some(saved) &&
        !(matches.sources.get("thinking") is Some(Argv | Env)) {
        saved.thinking
      } else {
        @options.thinking_mode(matches)
      }
      let raw_api_url : String = match matches.values.get("api-url") {
        Some([url, ..]) => url.trim().to_owned()
        _ => ""
      }
      let api_url = @cli.normalize_ollama_api_url(raw_api_url)
      let api_key = @cli.resolve_api_key(model, matches).unwrap_or(
        @cli.OllamaPlaceholderApiKey,
      )
      {
        model,
        thinking,
        reasoning_effort: None,
        api_url: Some(api_url),
        api_key,
        auth: None,
        provider: Some("ollama"),
      }
    }
    OpenAIOAuth => {
      if matches.sources.get("api-url") is Some(Argv) {
        fail("--api-url is not supported with --provider openai-oauth")
      }
      let store_path = @openai_oauth.default_store_path()
      let status = @openai_oauth.status(path=store_path) catch {
        err => fail("failed to read OpenAI OAuth status: \{err}")
      }
      guard status.signed_in else {
        fail(
          "OpenAI OAuth sign-in is required: run `openseek auth login openai`",
        )
      }
      let parsed_thinking = @options.thinking_mode(matches)
      let thinking = if recorded is Some(saved) &&
        !(matches.sources.get("thinking") is Some(Argv | Env)) {
        saved.thinking
      } else {
        parsed_thinking
      }
      let cached_models = @openai_oauth.load_cached_models(path=store_path) catch {
        _ => []
      }
      let explicit_window = @options.context_window()
      let use_supplied_model = match matches.sources.get("model") {
        Some(Argv) => true
        Some(Env) =>
          match raw_model_value(matches) {
            Some(slug) => !@cli.is_builtin_non_openai_model(slug)
            None => false
          }
        _ => false
      }
      let recorded_openai : (String, Int32)? = match recorded {
        Some(
          {
            model: Custom(slug, context_window~),
            provider: Some("openai_oauth"),
            ..
          },
        ) => Some((slug, context_window))
        Some({ model: Custom(slug, context_window~), provider: None, .. }) if @openai_oauth.find_model(
            cached_models, slug,
          )
          is Some(_) => Some((slug, context_window))
        _ => None
      }
      let (model, catalog_models) : (
        @deepseek.Model,
        Array[@openai_oauth.ModelInfo],
      ) = if use_supplied_model {
        guard raw_model_value(matches) is Some(slug) else {
          fail("a model needs a name")
        }
        if matches.sources.get("model") is Some(Argv) &&
          @cli.is_builtin_non_openai_model(slug) {
          fail("model \{slug} does not belong to provider openai-oauth")
        }
        let info_window = @openai_oauth.find_model(cached_models, slug).bind(info => {
          info.context_window
        })
        let saved_window = match recorded_openai {
          Some((saved_slug, w)) if saved_slug == slug => w
          _ => OpenAIOAuthFallbackContextWindow
        }
        let context_window = resolve_window(
          explicit_window, info_window, saved_window,
        )
        (Custom(slug, context_window~), cached_models)
      } else if recorded_openai is Some((slug, context_window)) {
        let info_window = @openai_oauth.find_model(cached_models, slug).bind(info => {
          info.context_window
        })
        (
          Custom(
            slug,
            context_window=resolve_window(
              explicit_window, info_window, context_window,
            ),
          ),
          cached_models,
        )
      } else {
        let live_models = if cached_models.is_empty() {
          @openai_oauth.fetch_models(path=store_path) catch {
            err => fail("failed to fetch OpenAI models: \{err}")
          }
        } else {
          cached_models
        }
        match @openai_oauth.default_model_slug(live_models) {
          Some(slug) => {
            let info_window = @openai_oauth.find_model(live_models, slug).bind(info => {
              info.context_window
            })
            let context_window = resolve_window(
              explicit_window,
              info_window,
              OpenAIOAuthFallbackContextWindow,
            )
            (Custom(slug, context_window~), live_models)
          }
          None =>
            fail(
              "no OpenAI models are available yet; run `openseek auth models` or pass --model <slug>",
            )
        }
      }
      let model_info = @openai_oauth.find_model(
        catalog_models,
        model.to_string(),
      )
      let supports_images = model_info.map(info => info.supports_images)
      let reasoning_effort : String? = if matches.sources.get(
          "reasoning-effort",
        )
        is Some(Argv) {
        @options.reasoning_effort(matches)
      } else if matches.sources.get("thinking") is Some(Argv) {
        None
      } else {
        match @options.reasoning_effort(matches) {
          Some(effort) => Some(effort)
          None =>
            if matches.sources.get("thinking") is Some(Env) {
              None
            } else {
              model_info.bind(info => info.default_reasoning_level)
            }
        }
      }
      {
        model,
        thinking,
        reasoning_effort,
        api_url: None,
        api_key: "",
        auth: Some(
          OpenAIOAuth(
            store_path~,
            config=@openai_oauth.Config::default(),
            supports_images~,
          ),
        ),
        provider: Some("openai_oauth"),
      }
    }
  }
}
