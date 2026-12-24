// Decode openseek's MCP server configuration — the de-facto standard
// `{ "mcpServers": { "<name>": { … } } }` shape, so an existing
// Claude/Cursor-style `mcp.json` can be pointed at directly. A server entry is
// either a stdio server (`"command"` + optional `"args"`/`"env"`) or a
// Streamable HTTP server (`"url"` + optional `"headers"` / `"headersHelper"`). File reading and
// JSON parsing are the caller's; this layer is pure and decodes a parsed `Json`.

///|
/// A headers helper executable and arguments after configuration variable expansion.
#derive(Eq, Debug)
pub(all) struct HeadersHelperCommand {
  command : String
  arguments : Array[String]
}

///|
/// Persistence scope for a server's discovered catalog metadata.
#derive(Eq, Debug)
pub(all) enum CatalogCache {
  Off
  Workspace
  Shared
}

///|
/// A configured MCP server: launched as a subprocess (stdio) or reached at a
/// Streamable HTTP endpoint.
#derive(Eq, Debug)
pub(all) enum McpServer {
  Stdio(
    name~ : String,
    command~ : String,
    args~ : Array[String],
    env~ : Map[String, String],
    catalog_cache~ : CatalogCache,
  )
  Http(
    name~ : String,
    url~ : String,
    headers~ : Map[String, String],
    headers_helper~ : HeadersHelperCommand?,
    oauth~ : OAuthConfig?,
    catalog_cache~ : CatalogCache,
  )
}

///|
/// The configured server's name (the key under `mcpServers`).
pub fn McpServer::name(self : McpServer) -> String {
  match self {
    Stdio(name~, ..) | Http(name~, ..) => name
  }
}

///|
/// The configured persistence scope for this server's discovered catalog.
pub fn McpServer::catalog_cache(self : McpServer) -> CatalogCache {
  match self {
    Stdio(catalog_cache~, ..) | Http(catalog_cache~, ..) => catalog_cache
  }
}

///|
/// What identifies the server to a person without echoing a secret: its
/// command (stdio), or its URL without userinfo and query (http). Arguments,
/// environment, and headers are left out because that is where tokens live.
pub fn McpServer::target(self : McpServer) -> String {
  match self {
    Stdio(command~, ..) => command
    Http(url~, ..) => redact_url(url)
  }
}

///|
/// Strip userinfo (`user:pass@`) and the query/fragment from `url`, keeping
/// scheme, host, and path — enough to identify the endpoint without echoing
/// embedded credentials.
fn redact_url(url : String) -> String {
  // Cut at the first `?` or `#`, then locate the authority after the FIRST
  // `://` anywhere — matching the decoder's leniency and staying fail-closed
  // for malformed values like `/https://user:secret@host` — and drop a
  // `userinfo@` that precedes any `/` in what follows. The userinfo arm is
  // start-anchored on purpose: an unanchored lexmatch arm SEARCHES, and would
  // redact an `@` sitting in the path.
  let kept = if url =~ (re"[?#]", before~, after=_) { before } else { url }
  let (prefix, rest) = if kept =~ (re"://", before~, after~) {
    ("\{before}://", after)
  } else {
    ("", kept)
  }
  lexmatch rest {
    re"^[^/@]*@" + (re"(.|\n)*$" as tail) => "\{prefix}\{tail}"
    _ => "\{prefix}\{rest}"
  }
}

///|
/// A malformed MCP configuration.
pub suberror ConfigError {
  Invalid(String)
}

///|
impl Show for ConfigError with fn output(self, logger) {
  match self {
    Invalid(message) => logger.write_string("mcp config error: \{message}")
  }
}

///|
/// Decode the parsed configuration into the list of configured servers. Raises
/// `ConfigError` when the shape is wrong. An empty `mcpServers` is allowed —
/// the caller decides whether zero servers is expected.
/// A stdio server's command, arguments, and environment values, and an HTTP
/// server's URL and header values, may reference `${VAR}` in the supplied
/// environment. Values are expanded once; missing variables are errors.
pub fn decode(
  json : Json,
  env~ : Map[String, String] = Map([]),
) -> Array[McpServer] raise {
  guard json is { "mcpServers": Object(servers), .. } else {
    raise Invalid("configuration is missing an `mcpServers` object")
  }
  [
    for name, entry in servers => decode_server(name, entry, env)
  ]
}

///|
/// Decode one server entry keyed by `name`: `"url"` marks a Streamable HTTP
/// server, `"command"` a stdio one; exactly one of the two must be present.
fn decode_server(
  name : String,
  entry : Json,
  env : Map[String, String],
) -> McpServer raise {
  if entry is { "url": _, .. } {
    return decode_http_server(name, entry, env)
  }
  guard entry is { "command": String(command), .. } else {
    raise Invalid(
      "server `\{name}` needs a string `command` (stdio) or `url` (http)",
    )
  }
  if entry is { "oauth": _, .. } {
    raise Invalid("OAuth requires an HTTP MCP server")
  }
  // A present-but-mistyped optional field is a config mistake, not an omission:
  // silently treating `"args": "--flag"` as no args would launch the server
  // wrong. Absent keys stay optional.
  let args = if entry is { "args": args_value, .. } {
    guard args_value is Array(items) else {
      raise Invalid("server `\{name}`: `args` must be an array of strings")
    }
    [
      for item in items => {
        guard item is String(arg) else {
          raise Invalid("server `\{name}`: every `args` entry must be a string")
        }
        expand_env(name, arg, env)
      }
    ]
  } else {
    []
  }
  let command = expand_env(name, command, env)
  let server_env = decode_string_map(name, entry, "env").map((_, value) => {
    expand_env(name, value, env)
  })
  let catalog_cache = decode_catalog_cache(name, entry, default=Workspace)
  Stdio(name~, command~, args~, env=server_env, catalog_cache~)
}

///|
/// Decode a Streamable HTTP server entry (its `url` key is already known to be
/// present).
fn decode_http_server(
  name : String,
  entry : Json,
  env : Map[String, String],
) -> McpServer raise {
  guard entry is { "url": String(url), .. } else {
    raise Invalid("server `\{name}`: `url` must be a string")
  }
  if entry is { "command": _, .. } {
    raise Invalid(
      "server `\{name}`: give `command` (stdio) or `url` (http), not both",
    )
  }
  let headers = decode_string_map(name, entry, "headers")
  let url = expand_env(name, url, env)
  let headers = headers.map((_, value) => expand_env(name, value, env))
  let headers_helper = if entry is { "headersHelper": value, .. } {
    guard value is Array([String(command), .. items]) else {
      raise Invalid(
        "server `\{name}`: `headersHelper` must be a nonempty array of strings",
      )
    }
    let command = expand_env(name, command, env)
    guard !command.is_empty() else {
      raise Invalid("server `\{name}`: `headersHelper` needs an executable")
    }
    let arguments = [
      for item in items => {
        guard item is String(argument) else {
          raise Invalid(
            "server `\{name}`: every `headersHelper` entry must be a string",
          )
        }
        expand_env(name, argument, env)
      }
    ]
    Some({ command, arguments, })
  } else {
    None
  }
  let oauth = match entry {
    { "oauth": value, .. } => Some(decode_oauth(value, name, env))
    _ => None
  }
  if oauth is Some(_) &&
    (
      headers_helper is Some(_) ||
      headers.keys().any(k => k.equal_ignore_ascii_case("authorization"))
    ) {
    raise Invalid(
      "server `\{name}`: oauth cannot be combined with Authorization or headersHelper",
    )
  }
  if oauth is Some(_) && !url.has_prefix("https://") {
    raise Invalid("OAuth MCP resources must use HTTPS")
  }
  let catalog_cache = decode_catalog_cache(
    name,
    entry,
    default=if headers_helper is Some(_) { Off } else { Shared },
  )
  Http(name~, url~, headers~, headers_helper~, oauth~, catalog_cache~)
}

///|
fn expand_env(
  name : String,
  text : String,
  env : Map[String, String],
) -> String raise ConfigError {
  let out = StringBuilder()
  let mut rest = text[:]
  while rest.split_once("${") is Some((prefix, tail)) {
    out.write_stringview(prefix)
    guard tail.split_once("}") is Some((variable, suffix)) &&
      !variable.is_empty() else {
      raise Invalid("server `\{name}`: malformed environment reference")
    }
    guard env.get(variable.to_owned()) is Some(value) else {
      raise Invalid(
        "server `\{name}`: environment variable `\{variable}` is not set",
      )
    }
    out.write_string(value)
    rest = suffix
  }
  out.write_stringview(rest)
  out.to_string()
}

///|
fn decode_catalog_cache(
  name : String,
  entry : Json,
  default~ : CatalogCache,
) -> CatalogCache raise ConfigError {
  guard entry is Object(fields) && fields.get("catalogCache") is Some(value) else {
    return default
  }
  match value {
    String("off") => Off
    String("workspace") => Workspace
    String("shared") => Shared
    _ =>
      raise Invalid(
        "server `\{name}`: `catalogCache` must be \"off\", \"workspace\", or \"shared\"",
      )
  }
}

///|
/// An optional object-of-strings field: absent yields empty, present-but-
/// mistyped is an error.
fn decode_string_map(
  name : String,
  entry : Json,
  field : String,
) -> Map[String, String] raise {
  let out : Map[String, String] = Map([])
  guard entry is Object(fields) && fields.get(field) is Some(value) else {
    return out
  }
  guard value is Object(vars) else {
    raise Invalid("server `\{name}`: `\{field}` must be an object of strings")
  }
  for key, item in vars {
    guard item is String(text) else {
      raise Invalid("server `\{name}`: every `\{field}` value must be a string")
    }
    out[key] = text
  }
  out
}

///|
/// Merge decoded configurations in order. A later entry replaces the whole
/// server with the same name, retaining its original position in the list.
/// Merge before connecting so overridden servers are never started.
pub fn merge(configs : Array[Array[McpServer]]) -> Array[McpServer] {
  let servers : Array[McpServer] = []
  let positions : Map[String, Int32] = Map([])
  for config in configs {
    for server in config {
      if positions.get(server.name()) is Some(index) {
        servers[index] = server
      } else {
        positions[server.name()] = servers.length()
        servers.push(server)
      }
    }
  }
  servers
}
