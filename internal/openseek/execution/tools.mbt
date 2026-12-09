///|
priv struct WebToolTarget {
  api_key : String
  endpoint_url : String?
}

///|
/// The extra tools a turn's registry carries on top of the built-ins:
/// `web_search` and `web_fetch` when a DeepSeek tool endpoint and credential
/// it accepts are in hand.
/// MCP servers' tools are not among them: scripts reach those through
/// `McpRegistry::endpoint`.
/// Model-initiated scouts and reviews run through hosted `mbtx` workflows.
///
/// `run`'s one-shot turn and `serve`'s long-lived loop wire the identical
/// set. They used to build it from two copies of the same expression, which is
/// two chances for one entry point to grow a tool surface the other does not
/// have.
pub fn build_extra_tools(
  model~ : @deepseek.Model,
  api_key~ : String,
  deepseek_api_key? : String,
  api_url? : String,
  web_search_url? : String,
  web_fetch_url? : String,
) -> Array[@agent_tool.AgentToolDefinition] {
  let tools = []
  if web_tool_target(
      model~,
      api_key~,
      api_url?,
      deepseek_api_key?,
      endpoint_url?=web_search_url,
    )
    is Some({ api_key, endpoint_url: search_url, }) {
    tools.push(@web_search.definition(api_key~, search_url?))
  }
  if web_tool_target(
      model~,
      api_key~,
      api_url?,
      deepseek_api_key?,
      endpoint_url?=web_fetch_url,
    )
    is Some({ api_key, endpoint_url: fetch_url, }) {
    tools.push(@web_fetch.definition(api_key~, fetch_url?))
  }
  tools
}

///|
/// Resolve the credential and optional endpoint override for a DeepSeek web
/// tool (`web_search` or `web_fetch`):
///
/// - When an explicit `endpoint_url` is configured (e.g. by the MoonBit 365
///   provider), DeepSeek runs reuse the turn's own credential against that
///   endpoint (and non-DeepSeek runs fall back to `deepseek_api_key`).
/// - Without an explicit `endpoint_url`, a custom `--api-url` disables the
///   tool entirely: with a custom chat endpoint in effect, the key in hand —
///   and the desktop-exported `$DEEPSEEK` — may belong to a third-party
///   gateway and must never be shipped to the official `api.deepseek.com`
///   endpoint.
/// - On official endpoints (`api_url` is `None`), a DeepSeek model reuses the
///   turn's own key and other providers use the dedicated `$DEEPSEEK` key.
fn web_tool_target(
  model~ : @deepseek.Model,
  api_key~ : String,
  api_url? : String,
  deepseek_api_key? : String,
  endpoint_url? : String,
) -> WebToolTarget? {
  let endpoint_url = if endpoint_url is Some(url) && !url.is_blank() {
    Some(url.trim().to_owned())
  } else if api_url is None {
    None
  } else {
    return None
  }
  match (model, deepseek_api_key) {
    (Deepseek(_), _) => Some({ api_key, endpoint_url, })
    (_, Some(key)) => Some({ api_key: key, endpoint_url, })
    _ => None
  }
}
