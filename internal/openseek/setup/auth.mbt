///|
/// Resolved model, thinking mode, endpoint override, and authentication source
/// for running an OpenSeek agent turn or serve loop.
pub struct ResolvedChatRuntime {
  model : @deepseek.Model
  thinking : @deepseek.ThinkingMode
  api_url : String?
  api_key : String
  auth : @client.AuthSource?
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
/// Resolve the active chat provider, credentials, and model for `run` / `serve`.
///
/// For API-key providers this preserves the existing behavior byte-for-byte.
/// For `openai-oauth`, credentials are validated against the local OAuth store
/// and models are never hardcoded: an explicit `--model`/`OPENSEEK_MODEL` is
/// passed through as an opaque `Custom` model (enriching its context window
/// from the live cached catalog when available), and omitting `--model` selects
/// the first visible model from the live ChatGPT Codex catalog.
pub async fn resolve_chat_runtime(
  matches : @argparse.Matches,
  recorded : @store.SessionModel?,
) -> ResolvedChatRuntime {
  match @cli.resolve_chat_provider(matches) {
    ApiKey => {
      let (model, thinking, api_url) = session_agent_settings(matches, recorded)
      if model is Custom(_, ..) && api_url is None {
        fail("an --api-url is required for custom model \{model}")
      }
      guard @cli.resolve_api_key(model, matches) is Some(api_key) else {
        fail("an API key is required for \{model}: pass --api-key")
      }
      { model, thinking, api_url, api_key, auth: None, }
    }
    OpenAIOAuth => {
      let store_path = @openai_oauth.default_store_path()
      let status = @openai_oauth.status(path=store_path) catch {
        err => fail("failed to read OpenAI OAuth status: \{err}")
      }
      guard status.signed_in else {
        fail(
          "OpenAI OAuth sign-in is required: run `openseek auth login openai`",
        )
      }
      let (_, parsed_thinking, api_url) = @options.agent_settings(matches)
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
      let model : @deepseek.Model = if matches.sources.get("model")
        is Some(Argv | Env) {
        guard raw_model_value(matches) is Some(slug) else {
          fail("a model needs a name")
        }
        let info_window = @openai_oauth.find_model(cached_models, slug).bind(info => {
          info.context_window
        })
        let context_window = resolve_window(
          explicit_window,
          info_window,
          OpenAIOAuthFallbackContextWindow,
        )
        Custom(slug, context_window~)
      } else if recorded is Some(saved) &&
        saved.model is Custom(slug, context_window~) {
        let info_window = @openai_oauth.find_model(cached_models, slug).bind(info => {
          info.context_window
        })
        Custom(
          slug,
          context_window=resolve_window(
            explicit_window, info_window, context_window,
          ),
        )
      } else {
        let live_models = if cached_models.is_empty() {
          @openai_oauth.fetch_models(path=store_path) catch {
            _ => []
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
            Custom(slug, context_window~)
          }
          None =>
            fail(
              "no OpenAI models are available yet; run `openseek auth models` or pass --model <slug>",
            )
        }
      }
      {
        model,
        thinking,
        api_url,
        api_key: "",
        auth: Some(
          OpenAIOAuth(store_path~, config=@openai_oauth.Config::default()),
        ),
      }
    }
  }
}
