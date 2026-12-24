// Connect configured MCP servers and keep what each offers: the catalog that
// scripts search and call through the tools SDK's `mcp` package. Nothing here
// becomes an agent tool; the host routes calls by server and tool name.

///|
/// Cap on a single tool result's JSON-encoded length, so a large MCP payload
/// cannot blow up the context. Results reach scripts through the MCP host,
/// whose replies are limited to 64K characters once serialized (`mcp/host`
/// replaces a larger reply with an error after the call already ran).
/// Bounding the escaped text below that, with room for the reply envelope and
/// the truncation note, keeps every accepted result deliverable; the tail is
/// dropped with a note.
const MaxToolOutputChars : Int32 = 60000

///|
/// The deadline for a connected server to answer `tools/list` (including
/// pagination), so a wedged server delays the script that reached it instead
/// of hanging it.
const DefaultDiscoveryTimeoutMs : Int32 = 30000

///|
/// The deadline for one proxied `tools/call`: a wedged-but-alive server becomes
/// a tool error instead of parking the turn forever (matching the repo rule that
/// every hang-capable tool call is bounded, like the shell's).
const CallTimeoutMs : Int32 = 120000

///|
/// How long a script's call or search waits for a server that is still
/// connecting. A server may never settle (a headers helper waiting on the
/// user has no deadline), so the wait is bounded. A call's wait counts
/// against its `CallTimeoutMs`, which keeps every reply within the SDK's
/// 125-second request deadline; a listing request waits for nothing else,
/// so a search's wait alone stays within it.
const ConnectWaitMs : Int32 = 60000

///|
/// Cap on one tool's description in the catalog, so a misbehaving server
/// cannot crowd the pages a script renders.
const MaxDescriptionChars : Int32 = 1024

///|
/// Cap on one serialized schema in the catalog. With the other caps it bounds
/// an item well below an MCP host reply, which carries at least one whole
/// item.
const MaxSchemaChars : Int32 = 16384

///|
/// Cap on a server's instructions or error in the catalog.
const MaxServerTextChars : Int32 = 4000

///|
/// What connecting one configured server came to.
pub enum Connection {
  /// Connected and offering tools, through this client. The client stays open
  /// for as long as the scope lives, so it also says whether the connection
  /// has been lost since.
  Live(@mcp.McpClient)
  /// Connected, offered no tools, and was released.
  NoTools
  /// It could not be started, reached, or asked for its tools; the text says
  /// which and why.
  Failed(String)
}

///|
/// One configured server with what connecting to it came to, the instructions
/// it sent, and the tools it offers under its own names (empty unless the
/// connection is `Live`).
pub struct ServerEntry {
  server : @config.McpServer
  connection : Connection
  instructions : String?
  tools : Array[@mcp.McpTool]
}

///|
/// What calling one MCP tool came to.
pub struct CallOutput {
  content : String
  images : Array[@protocol.Image]
  is_error : Bool
  data : Json?
}

///|
/// Construct a tool call output.
pub fn CallOutput::CallOutput(
  content : String,
  images~ : Array[@protocol.Image] = [],
  is_error~ : Bool = false,
  data? : Json,
) -> CallOutput {
  { content, images, is_error, data, }
}

///|
/// One configured server and the task that connects it in the background (see
/// `Server::Server`), whose result is what connecting came to. It has no task until a
/// script first reaches it.
struct Server {
  config : @config.McpServer
  group : @async.TaskGroup
  on_change : (() -> Unit)?
  client_name : String
  client_version : String
  workspace_root : String?
  cache : CatalogCache?
  mut credential : Result[@oauth.Credential?, Error]
  mut checking : @async.Task[Unit]?
  mut connecting : @async.Task[ServerEntry]?
  connect : (Result[@oauth.Credential?, Error]) -> @async.Task[ServerEntry]
}

///|
/// The configuration this server connects with.
pub fn Server::config(self : Server) -> @config.McpServer {
  self.config
}

///|
/// `config`, to connect in a task of its own on `group` once a script
/// first reaches it (see `settle`, `catalog`, and `Server::call`); nothing
/// connects here.
/// A server that never settles (a stuck headers helper, say) holds back only
/// its own task, which ends with the group. A failure the task returns is also
/// reported as the event it always was. The connection's reader/writer tasks
/// run on `group` and live until it ends. `on_change` runs each time
/// what `try_wait` reads may have changed — the server started connecting or
/// settled, or its connection closed — and must not block.
pub fn Server::Server(
  group : @async.TaskGroup,
  config : @config.McpServer,
  client_name~ : String,
  client_version~ : String,
  workspace_root? : String,
  discovery_timeout_ms~ : Int32 = DefaultDiscoveryTimeoutMs,
  cache? : CatalogCache,
  on_change? : () -> Unit,
) -> Server {
  {
    config,
    group,
    on_change,
    client_name,
    client_version,
    workspace_root,
    cache,
    credential: Ok(None),
    checking: None,
    connecting: None,
    connect: credential => {
      group.spawn(no_wait=true, () => {
        let entry = connect_server(
          group,
          config,
          credential,
          client_name~,
          client_version~,
          workspace_root?,
          discovery_timeout_ms~,
          cache?,
        )
        if on_change is Some(on_change) {
          // The close handler goes on first, so a connection that closes
          // from here on reports itself, and one already closed shows as
          // lost.
          if entry.connection is Live(client) {
            client.set_close_handler(on_change)
          }
          on_change()
        }
        entry
      })
    },
  }
}

///|
/// The task connecting this server, started now if it has not been.
fn Server::task(self : Server) -> @async.Task[ServerEntry] {
  match self.connecting {
    Some(task) => task
    None => {
      let task = (self.connect)(self.credential)
      self.connecting = Some(task)
      if self.on_change is Some(on_change) {
        on_change()
      }
      task
    }
  }
}

///|
/// Start credential lookup on the server's group so the caller can stop
/// waiting at its deadline while a rotating refresh completes and is saved.
fn Server::start_credential_check(self : Server) -> @async.Task[Unit] {
  if self.checking is Some(task) {
    let pending = (task.try_wait() is None) catch { _ => false }
    if pending {
      return task
    }
  }
  let first = !self.started()
  let task = self.group.spawn(no_wait=true, allow_failure=true, () => {
    self.check_credential()
    // Continue connecting even if the caller already stopped waiting.
    ignore(self.task())
  })
  self.checking = Some(task)
  if first && self.on_change is Some(on_change) {
    on_change()
  }
  task
}

///|
async fn Server::ready(self : Server) -> ServerEntry {
  if self.config is Http(oauth=Some(_), ..) {
    self.start_credential_check().wait()
  }
  self.task().wait()
}

///|
/// Whether this server has started connecting, which it does when a script
/// first reaches it.
pub fn Server::started(self : Server) -> Bool {
  self.checking is Some(_) || self.connecting is Some(_)
}

///|
/// What connecting this server came to, or `None` while it has not started or
/// is still connecting, as `Task::try_wait` reads its task — except that a
/// task cancelled with its group, which only happens as the engine shuts down,
/// reads as `None` rather than raising.
pub fn Server::try_wait(self : Server) -> ServerEntry? {
  guard self.connecting is Some(task) else { return None }
  task.try_wait() catch {
    _ => None
  }
}

///|
/// What connecting this server comes to, starting it first if it has not
/// started. Cancellation propagates.
pub async fn Server::settled(self : Server) -> ServerEntry {
  self.ready()
}

///|
/// What connecting this server came to, starting it first if it has not
/// started, and waiting up to `timeout_ms` for it to settle: `None` when it is
/// still connecting by then.
async fn Server::wait(self : Server, timeout_ms~ : Int32) -> ServerEntry? {
  @async.with_timeout_opt(timeout_ms, () => self.ready())
}

///|
/// Wait until the servers a search needs have settled: the one named
/// `server`, or every server when none is named (one not configured needs
/// nothing), starting any of them that has not started. The wait ends after
/// `timeout_ms` whatever is left; a server still connecting then is listed as
/// such.
pub async fn settle(
  servers : Array[Server],
  server? : String,
  timeout_ms~ : Int32 = ConnectWaitMs,
) -> Unit {
  let waiting = servers.filter(configured => {
    match server {
      Some(name) => name == configured.config.name()
      None => true
    }
  })
  ignore(
    @async.with_timeout_opt(timeout_ms, () => {
      @async.with_task_group(group => {
        for configured in waiting {
          group.spawn_bg(() => ignore(configured.ready()))
        }
      })
    }),
  )
}

///|
/// Call `tool` of this server, as `ServerEntry::call` does, once it has
/// settled, starting it first if it has not started. A
/// server still connecting is waited for up to `wait_ms`, and is an
/// error result saying so when it has not settled by then. The wait counts
/// against the call's deadline.
pub async fn Server::call(
  self : Server,
  tool : String,
  arguments : Json,
  wait_ms~ : Int32 = ConnectWaitMs,
) -> CallOutput {
  let started = @async.now()
  guard self.wait(timeout_ms=wait_ms) is Some(entry) else {
    let (message, _) = cap_serialized(
      "MCP server `\{self.config.name()}` is still connecting after \{wait_ms / 1000}s; try again later",
      MaxToolOutputChars,
    )
    return CallOutput(message, is_error=true)
  }
  let waited = (@async.now() - started).to_int()
  entry.call(tool, arguments, timeout_ms=CallTimeoutMs - waited)
}

///|
/// Call `tool` of this server. A server that is not connected, or that does
/// not offer `tool`, is an error result naming what went wrong; so is a call
/// the server fails, loses the connection on, or does not answer within
/// `timeout_ms`.
pub async fn ServerEntry::call(
  self : ServerEntry,
  tool : String,
  arguments : Json,
  timeout_ms~ : Int32 = CallTimeoutMs,
) -> CallOutput {
  let server = self.server.name()
  match self.connection {
    Live(client) if self.tools.iter().any(offered => offered.name == tool) =>
      call_tool(client, tool, arguments, timeout_ms~)
    Live(_) => {
      let (message, _) = cap_serialized(
        "MCP server `\{server}` has no tool `\{tool}`; find its tools with `@mcp.search(server=\{Json(server).stringify()})`",
        MaxToolOutputChars,
      )
      CallOutput(message, is_error=true)
    }
    NoTools =>
      CallOutput("MCP server `\{server}` offers no tools", is_error=true)
    Failed(error) => {
      let (message, _) = cap_serialized(
        "MCP server `\{server}` is unavailable: \{error}",
        MaxToolOutputChars,
      )
      CallOutput(message, is_error=true)
    }
  }
}

///|
/// Resolve the catalog for a search targeting `server` (or every server when
/// `None`). Eligible idle servers with a fresh, valid disk cache entry satisfy
/// the search without connecting; misses, uncacheable servers, and already-
/// started servers settle concurrently within `timeout_ms`.
pub async fn catalog(
  servers : Array[Server],
  server? : String,
  timeout_ms~ : Int32 = ConnectWaitMs,
) -> Array[Json] {
  let target_indices : Array[Int32] = []
  for index, configured in servers {
    match server {
      Some(name) if name != configured.config.name() => ()
      _ => target_indices.push(index)
    }
  }
  let cached_hits : Map[Int32, CatalogSnapshot] = Map([])
  ignore(
    @async.with_timeout_opt(timeout_ms, () => {
      // Concurrently probe disk cache for idle cache-eligible targets.
      @async.with_task_group(group => {
        for index in target_indices {
          let configured = servers[index]
          if !configured.started() && configured.cache is Some(cache) {
            group.spawn_bg(() => {
              let oauth_generation : String? = match configured.config {
                Http(url~, oauth=Some(oauth), ..) =>
                  @oauth.generation(url, oauth) catch {
                    _ => None
                  }
                _ => None
              }
              if cache.read(
                  configured.config,
                  client_name=configured.client_name,
                  client_version=configured.client_version,
                  workspace_root?=configured.workspace_root,
                  oauth_generation?,
                )
                is Some(snapshot) {
                cached_hits[index] = snapshot
              }
            })
          }
        }
      })
      // Settle every target that did not hit cache (including already-started
      // OAuth servers so credential changes are rechecked).
      @async.with_task_group(group => {
        for index in target_indices {
          if !cached_hits.contains(index) {
            let configured = servers[index]
            group.spawn_bg(() => ignore(configured.ready()))
          }
        }
      })
    }),
  )
  catalog_items_with_cache(servers, cached_hits)
}

///|
/// The catalog as scripts download it: each server, then its tools, in
/// configuration order. A server is `{"server", "instructions"?, "error"?}`,
/// with `error` when it failed to connect or its connection was lost; a tool
/// is `{"server", "tool": {"name", "description", "input_schema",
/// "output_schema"?}}`. Server-supplied parts are capped so any one item fits
/// an MCP host reply: descriptions, instructions, and errors are cut and marked, an
/// arguments schema that is not an object or is oversized becomes the open
/// object schema (the server still validates its arguments), and an oversized
/// result schema is dropped, since it only helps whoever reads `data`. A
/// server still connecting is listed as unavailable, saying so, until it
/// settles, and so is one that connects on demand and has not started.
pub fn catalog_items(servers : Array[Server]) -> Array[Json] {
  catalog_items_with_cache(servers, Map([]))
}

///|
fn catalog_items_with_cache(
  servers : Array[Server],
  cached_hits : Map[Int32, CatalogSnapshot],
) -> Array[Json] {
  let items : Array[Json] = []
  for index, configured in servers {
    let server = configured.config.name()
    let settled = configured.try_wait()
    match settled {
      Some({ connection: Failed(error), .. }) =>
        push_catalog_error(items, server, error)
      Some({ connection: Live(client), .. }) if client.is_closed() =>
        push_catalog_error(items, server, "the connection was lost")
      Some(entry) =>
        push_catalog_snapshot(
          items,
          server,
          project_snapshot(entry.instructions, entry.tools),
        )
      None if configured.started() =>
        push_catalog_error(
          items, server, "still connecting; search again from a later script",
        )
      None =>
        match cached_hits.get(index) {
          Some(snapshot) => push_catalog_snapshot(items, server, snapshot)
          None =>
            push_catalog_error(
              items,
              server,
              "not connected yet; search it by name, `@mcp.search(server=\{Json(server).stringify()})`, to connect it",
            )
        }
    }
  }
  items
}

///|
/// `text` cut to `limit` whole characters, ending in `…` when anything was
/// dropped.
fn cut(text : String, limit : Int32) -> String {
  let (kept, truncated) = cap_chars(text, limit)
  if truncated {
    "\{kept}…"
  } else {
    kept
  }
}

///|
/// Connect one server and return what that came to with the instructions it
/// sent and its tools — no tools on any failure (reported as an event),
/// including discovery outrunning `discovery_timeout_ms`, so a server that
/// handshakes but never answers `tools/list` cannot hang the script waiting
/// for it.
/// Cancellation propagates.
async fn connect_server(
  group : @async.TaskGroup,
  server : @config.McpServer,
  credential : Result[@oauth.Credential?, Error],
  client_name~ : String,
  client_version~ : String,
  workspace_root? : String,
  discovery_timeout_ms~ : Int32,
  cache? : CatalogCache,
) -> ServerEntry {
  let name = server.name()
  fn unavailable(connection : Connection) -> ServerEntry {
    { server, connection, instructions: None, tools: [], }
  }

  let oauth_generation : String? = match credential {
    Ok(Some(cred)) => cred.generation
    _ => None
  }
  // A connected server, normalized across transports: the initialized client
  // and its initialization result; closing the client tears the transport
  // (and, for stdio, the process) down.
  let (client, init) : (@mcp.McpClient, @mcp.InitializeResult) = try {
    match server {
      // A stdio server runs in the agent's workspace, not openseek's invocation
      // directory, so cwd-sensitive servers and relative args target the same
      // tree the built-in tools do.
      Stdio(command~, args~, env~, ..) => {
        let connection = @stdio.connect(
          group,
          command~,
          args~,
          env~,
          cwd?=workspace_root,
          client_name~,
          client_version~,
        )
        (connection.client(), connection.init())
      }
      Http(url~, headers~, headers_helper~, oauth~, ..) => {
        // Resolve configuration before connecting. The transport receives only
        // ordinary headers; helper output overrides static keys regardless of case.
        let resolved : Map[String, String] = Map([])
        for name, value in headers {
          resolved[name.to_lower()] = value
        }
        if headers_helper is Some(helper) {
          for name, value in run_headers_helper(helper, cwd?=workspace_root) {
            resolved[name.to_lower()] = value
          }
        }
        if oauth is Some(_) {
          let token = match credential {
            Ok(Some(cred)) => cred.access_token
            Ok(None) =>
              fail("Connect this server in Settings > MCP before using it")
            Err(error) => raise error
          }
          resolved["authorization"] = "Bearer \{token}"
        }
        let connection = @streamhttp.connect(
          group,
          url~,
          headers=resolved,
          client_name~,
          client_version~,
        )
        (connection.client(), connection.init())
      }
    }
  } catch {
    error => {
      let error = "\{error}"
      @emit.emit(McpConnectFailed(server=name, error~))
      return unavailable(Failed(error))
    }
  }
  // Keep `client` closed on cancellation across both discovery and inline
  // cache persistence.
  errdefer client.close()
  let discovered = @async.with_timeout(discovery_timeout_ms, () => {
    discover(name, client)
  }) catch {
    @async.TimeoutError => {
      client.close()
      @emit.emit(McpListToolsTimeout(server=name))
      return unavailable(Failed("timed out listing its tools"))
    }
    error => {
      client.close()
      let error = "\{error}"
      @emit.emit(McpListToolsFailed(server=name, error~))
      return unavailable(Failed("listing its tools failed: \{error}"))
    }
  }
  // A server with nothing to offer is useless for the rest of the session:
  // release its process and tasks instead of holding them on the scope.
  if discovered.is_empty() {
    @emit.emit(McpNoTools(server=name))
    client.close()
    if cache is Some(cache) {
      cache.remove(
        server,
        client_name~,
        client_version~,
        workspace_root?,
        oauth_generation?,
      )
    }
    return unavailable(NoTools)
  }
  if cache is Some(cache) {
    let observed_at_ms = @async.now()
    let snapshot = project_snapshot(init.instructions, discovered)
    cache.write(
      server,
      snapshot,
      observed_at_ms~,
      client_name~,
      client_version~,
      workspace_root?,
      oauth_generation?,
    )
    // `atomic_file` protects its final rename from cancellation, so a cancel
    // arriving during rename resumes normally; surface it now so `errdefer`
    // closes this superseded client.
    if @async.is_being_cancelled() {
      @async.pause()
    }
    cache.schedule_prune(group)
  }
  {
    server,
    connection: Live(client),
    instructions: init.instructions,
    tools: discovered,
  }
}

///|
/// The tools `client` offers, in listing order, without exact repeats of one
/// name (a misbehaving server aliasing one method), which are reported and
/// skipped. Raises if the server's `tools/list` fails.
pub async fn discover(
  server : String,
  client : @mcp.McpClient,
) -> Array[@mcp.McpTool] {
  let seen : Set[String] = Set([])
  let tools = []
  for tool in client.list_tools() {
    if seen.contains(tool.name) {
      @emit.emit(McpToolDuplicate(server~, tool=tool.name))
      continue
    }
    seen.insert(tool.name)
    tools.push(tool)
  }
  tools
}

///|
/// Proxy a tool call to the MCP server and map the result into a `CallOutput`:
/// the rendered text as content, image content as images, and any
/// `structuredContent` as data.
/// A JSON-RPC / transport failure, and a call the server does not answer
/// within `timeout_ms`, becomes an error result; a tool-level failure is
/// surfaced via `is_error`.
pub async fn call_tool(
  client : @mcp.McpClient,
  tool : String,
  args : Json,
  timeout_ms~ : Int32 = CallTimeoutMs,
) -> CallOutput {
  let outcome = @async.with_timeout_opt(timeout_ms, () => {
    client.call_tool(name=tool, arguments=args)
  }) catch {
    error => {
      // The assembled text carries server-supplied strings (the tool name and
      // error message): cap the whole response so it cannot bypass the
      // context-size protection.
      let (message, _) = cap_serialized(
        "MCP tool `\{tool}` call failed: \{error}",
        MaxToolOutputChars,
      )
      return CallOutput(message, is_error=true)
    }
  }
  guard outcome is Some(result) else {
    let (message, _) = cap_serialized(
      "MCP tool `\{tool}` timed out after \{timeout_ms / 1000}s",
      MaxToolOutputChars,
    )
    return CallOutput(message, is_error=true)
  }
  // Render the server's content blocks as text and images. Structured output
  // travels separately as `data` when it fits whole beside the text.
  let rendered = result.render()
  let (content, truncated) = cap_serialized(rendered.text, MaxToolOutputChars)
  let text = if truncated {
    "\{content}\n<system>truncated=true shown_chars=\{content.char_length()} max_output_chars=\{MaxToolOutputChars}</system>"
  } else {
    content
  }
  let data = result.structured_content.filter(value => {
    Json(text).stringify().length() + value.stringify().length() <=
    MaxToolOutputChars
  })
  CallOutput(text, images=rendered.images, is_error=result.is_error, data?)
}

///|
/// Truncate `text` to its longest prefix of whole characters whose JSON string
/// encoding is at most `limit` characters long, reporting whether anything was
/// dropped. Escaping (quotes, backslashes, control characters) can make the
/// encoding several times longer than the text, so the cut is searched against
/// the real encoding rather than estimated.
fn cap_serialized(text : String, limit : Int32) -> (String, Bool) {
  fn fits(prefix : String) -> Bool {
    Json(prefix).stringify().length() <= limit
  }

  if fits(text) {
    return (text, false)
  }
  // A longer prefix never encodes shorter, so the kept length is monotone.
  let mut fitting = 0
  let mut too_long = text.char_length()
  while too_long - fitting > 1 {
    let middle = fitting + (too_long - fitting) / 2
    if fits(cap_chars(text, middle).0) {
      fitting = middle
    } else {
      too_long = middle
    }
  }
  (cap_chars(text, fitting).0, true)
}

///|
/// Truncate `text` to at most `limit` whole characters (never splitting a
/// surrogate pair), reporting whether anything was dropped.
fn cap_chars(text : String, limit : Int32) -> (String, Bool) {
  let kept = StringBuilder()
  for ch in text; count = 0 {
    if count >= limit {
      return (kept.to_string(), true)
    }
    kept.write_char(ch)
    continue count + 1
  }
  (kept.to_string(), false)
}

///|
/// A login/logout changes the credential without requiring an engine restart.
async fn Server::check_credential(self : Server) -> Unit {
  guard self.config is Http(url~, oauth=Some(oauth), ..) else { return }
  // The connection uses this snapshot. Compare usable credentials (both token
  // and generation) and pass each lookup failure through to the connection's
  // error report.
  let credential = try @oauth.credential(url, oauth) catch {
    error => Err(error)
  } noraise {
    cred => Ok(cred)
  }
  if credential is Ok(cred) &&
    self.credential is Ok(previous) &&
    cred == previous {
    return
  }
  if self.try_wait() is Some({ connection: Live(client), .. }) {
    client.close()
  }
  if self.connecting is Some(task) {
    task.cancel()
  }
  self.connecting = None
  self.credential = credential
}
