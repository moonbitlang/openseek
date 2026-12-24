// User MCP configuration lives beside the global session store, in the de-facto
// `{"mcpServers": {...}}` shape the engine's `--mcp-config` decodes.
//
// The host points every engine it starts at the file and never interprets
// it — the engine connects the servers and reports what it could not use.
// An engine connects them once, when it starts, so the host also reads the
// file before each prompt and keeps a digest of it in the engine
// fingerprint: an edit starts a new engine on the next prompt.
//
// Host and engine each read the file, a moment apart. An edit that lands
// between the two leaves the engine running newer content than the digest
// the host recorded; the next prompt sees a different digest and starts one
// more engine than was needed. Only an edit that is also undone inside that
// moment goes unnoticed, until the file changes again.

///|
/// Host MCP state shared by the engines managed by this Desktop host.
priv struct McpState {
  // Engines receive access to this server through their environment.
  server : @mcp.Server?
  // The latest launch owns error reporting even if it exits before loading
  // MCP; older engines never take ownership back.
  mut current_engine_id : String?
  // Errors already forwarded to pages, keyed by source file. Successful
  // configuration loading forgets repaired files without repeating failures.
  mut errors : Map[String, String]
}

///|
/// Where the desktop looks for the user's MCP server configuration, or
/// `None` when the host has no home directory to look in. The user writes
/// the file by hand; the host only reads it.
fn mcp_config_path(
  workspaces : @workspaces.Registry,
) -> @pathx.Absolute? raise @workspaces.WorkspaceError {
  guard workspaces.global_store_root() is Some(root) else { return None }
  Some(root.join("mcp.json"))
}

///|
/// What the host found in the configuration file. A file that exists but
/// cannot be read is its own observation, not an absent one: the engine is
/// still pointed at it and reports the failure.
priv enum McpConfigRevision {
  /// The SHA-256 of the file's content, in hex. A run config can outlive the
  /// read, so what it keeps of the file must not grow with the file.
  Digest(String)
  ReadFailed(String)
}

///|
/// The revision of a file holding `text`.
fn McpConfigRevision::of_text(text : String) -> McpConfigRevision {
  Digest(@crypto.bytes_to_hex_string(@crypto.sha256(@utf8.encode(text))))
}

///|
/// The user's MCP configuration as the host found it for one run.
priv struct McpConfig {
  path : @pathx.Absolute
  revision : McpConfigRevision
}

///|
/// Read the user's MCP configuration. An absent file is the ordinary
/// unconfigured state and names nothing, which leaves an
/// `OPENSEEK_MCP_CONFIG` inherited from the launching shell in effect exactly
/// as it is for the CLI. Called before the workspace lifecycle lock is taken,
/// never under it.
async fn resolved_mcp_config(workspaces : @workspaces.Registry) -> McpConfig? {
  guard mcp_config_path(workspaces) is Some(path) else { return None }
  let text = @fsx.read_text_if_exists(path.to_path()) catch {
    error => return Some({ path, revision: ReadFailed("\{error}"), })
  }
  guard text is Some(text) else { return None }
  Some({ path, revision: McpConfigRevision::of_text(text), })
}

///|
/// The fingerprint component for a run's MCP configuration. The tags keep a
/// read failure from ever colliding with a digest of the same text.
fn mcp_config_fingerprint(config : McpConfig?) -> String {
  guard config is Some({ path, revision, }) else { return "none" }
  match revision {
    Digest(digest) => "sha256\u{1}\{path}\u{1}\{digest}"
    ReadFailed(error) => "unreadable\u{1}\{path}\u{1}\{error}"
  }
}

///|
/// Pass the bundled skill library directly to the engine. Explicit user
/// configuration and the environment fallback override same-named servers
/// from the skill.
fn engine_mcp_args(
  config? : McpConfig,
  skills_dir? : @pathx.Path,
  env~ : Map[String, String],
  host_mcp~ : Bool,
) -> Array[String] raise @pathx.ResolveError {
  let args : Array[String] = []
  if host_mcp && skills_dir is Some(skills) {
    args.push("--skills-dir=\{skills.resolve()}")
  }
  if config is Some(mcp) {
    args.push("--mcp-config=\{mcp.path}")
  } else if host_mcp &&
    env.get("OPENSEEK_MCP_CONFIG") is Some(path) &&
    !path.is_empty() {
    args.push("--mcp-config=\{path}")
  }
  args
}
