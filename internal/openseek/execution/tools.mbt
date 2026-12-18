///|
priv struct WebSearchTarget {
  api_key : String
  search_url : String?
}

///|
/// The extra tools a turn's registry carries on top of the built-ins:
/// `web_search` when a search endpoint and credential it accepts are in hand.
/// MCP servers' tools are not among them: scripts reach those through
/// `McpRegistry::endpoint`.
/// Model-initiated scouts and reviews run through hosted `mbtx` workflows.
///
/// `run`'s one-shot turn and `serve`'s long-lived loop wire the identical
/// set. They used to build it from two copies of the same expression, which is
/// two chances for one entry point to grow a tool surface the other does not
/// have.
pub fn build_extra_tools(
  chat~ : @setup.ResolvedChatRuntime,
  deepseek_api_key? : String,
  web_search_url? : String,
) -> Array[@agent_tool.AgentToolDefinition] {
  let tools = []
  if web_search_target(
      model=chat.model,
      api_key?=chat.static_api_key(),
      api_url?=chat.api_url,
      deepseek_api_key?,
      web_search_url?,
    )
    is Some({ api_key, search_url, }) {
    tools.push(@web_search.definition(api_key~, search_url?))
  }
  tools
}

///|
/// Resolve the credential and optional endpoint override for `web_search`:
///
/// - When an explicit `web_search_url` is configured (e.g. by the MoonBit 365
///   provider), DeepSeek runs reuse the turn's own credential against that
///   endpoint (and non-DeepSeek runs fall back to `deepseek_api_key`).
/// - Without an explicit `web_search_url`, a custom `--api-url` disables the
///   tool entirely: with a custom chat endpoint in effect, the key in hand —
///   and the desktop-exported `$DEEPSEEK` — may belong to a third-party
///   gateway and must never be shipped to the official `api.deepseek.com`
///   endpoint.
/// - On official endpoints (`api_url` is `None`), a DeepSeek model reuses the
///   turn's own key and other providers use the dedicated `$DEEPSEEK` key.
fn web_search_target(
  model~ : @deepseek.Model,
  api_key? : String,
  api_url? : String,
  deepseek_api_key? : String,
  web_search_url? : String,
) -> WebSearchTarget? {
  let search_url = if web_search_url is Some(url) && !url.is_blank() {
    Some(url.trim().to_owned())
  } else if api_url is None {
    None
  } else {
    return None
  }
  match (model, api_key, deepseek_api_key) {
    (Deepseek(_), Some(key), _) => Some({ api_key: key, search_url, })
    (_, _, Some(key)) => Some({ api_key: key, search_url, })
    _ => None
  }
}
