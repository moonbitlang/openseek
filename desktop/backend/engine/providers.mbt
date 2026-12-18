///|
const OpenRouterChatCompletionsUrl = "https://openrouter.ai/api/v1/chat/completions"

///|
priv struct Provider {
  api_url : String?
  api_key : String?
}

///|
fn EngineSettings::provider_config(
  self : EngineSettings,
  provider : ApiProvider,
) -> Provider {
  self.providers
  .get(provider.wire())
  .unwrap_or({ api_url: None, api_key: None, })
}

///|
/// Root and version-root URLs are base URLs. Other paths are complete custom
/// endpoints and must not be rewritten. Queries belong after the appended path.
fn normalize_custom_api_url(value : String) -> String raise EngineError {
  let value = value.trim()
  let url = @url.Url::parse(value) catch {
    _ => raise EngineError("Enter a valid HTTP or HTTPS endpoint URL")
  }
  guard (url.scheme == "http" || url.scheme == "https") && url.host is Some(_) else {
    raise EngineError("Enter a valid HTTP or HTTPS endpoint URL")
  }
  guard url.fragment is None else {
    raise EngineError("Endpoint URL must not contain a fragment (#)")
  }
  let path = url.pathname().trim_end(chars="/").to_owned()
  if path.is_empty() || path =~ re"/v[0-9]+$" {
    url.set_pathname("\{path}/chat/completions")
    url.to_string()
  } else {
    value.to_owned()
  }
}
