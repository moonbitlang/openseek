// Launch an MCP server as a subprocess and speak MCP to it over stdio.

///|
/// The default handshake deadline: a server that does not answer `initialize`
/// within this many milliseconds is abandoned (so a non-MCP or wedged child
/// cannot hang the caller).
const DefaultHandshakeTimeoutMs : Int32 = 30000

///|
/// Grace window after closing the child's stdin (EOF) before escalating to
/// `SIGTERM` -> `SIGKILL`, following the MCP stdio shutdown lifecycle.
const StdinEofGraceMs : Int32 = 2000

///|
/// A live stdio MCP connection: the initialized client. Its reader/writer tasks
/// run on the task group passed to `connect`; the connection is torn down when
/// that group ends, or eagerly via `shutdown`.
struct StdioConnection {
  client : @mcp.McpClient
  init : @mcp.InitializeResult
}

///|
/// The initialized MCP client to issue `list_tools` / `call_tool` against.
pub fn StdioConnection::client(self : StdioConnection) -> @mcp.McpClient {
  self.client
}

///|
/// What discovery or legacy initialization reported.
pub fn StdioConnection::init(self : StdioConnection) -> @mcp.InitializeResult {
  self.init
}

///|
/// Tear the connection down eagerly: cancel the reader/writer tasks, close the
/// pipes (the child sees stdin EOF), and terminate the process. Idempotent.
pub fn StdioConnection::shutdown(self : StdioConnection) -> Unit {
  self.client.close()
}

///|
/// Spawn `command args...` as an MCP server, wire an NDJSON transport to a
/// JSON-RPC client (with its reader and writer tasks on `group`), run the MCP
/// discovery probe, falling back on non-modern peer errors or probe timeout to
/// the legacy handshake, all under `handshake_timeout_ms`. Return the connected
/// connection. Raises if the process cannot start, the handshake fails, or the
/// handshake times out (`@async.TimeoutError`) — terminating the process and
/// closing the pipes in every failure case so nothing leaks. The server inherits
/// openseek's environment (so it always has `PATH`, `HOME`, etc.); `env` adds to
/// and overrides it.
pub async fn connect(
  group : @async.TaskGroup,
  command~ : String,
  args~ : Array[String],
  env? : Map[String, String],
  cwd? : String,
  client_name~ : String,
  client_version~ : String,
  handshake_timeout_ms~ : Int32 = DefaultHandshakeTimeoutMs,
) -> StdioConnection {
  // `FeedFromParent` and `Collect` give the parent its pipe ends on the
  // process handle; `spawn` owns and closes the child ends. `no_wait`: the group
  // terminates the server at teardown rather than waiting for an exit that only
  // comes once its stdin is closed.
  let process = @process.spawn(
    group,
    command,
    args,
    extra_env?=env,
    inherit_env=true,
    stdin=FeedFromParent,
    stdout=Collect,
    cwd?=cwd.map(dir => dir.clamped_view()),
    no_wait=true,
  )
  let stdin_writer = process.stdin
  let stdout_reader = process.stdout
  let transport = NdjsonTransport::NdjsonTransport(
    stdout_reader.text,
    stdin_writer.text,
  )
  let client = @jsonrpc.Client(transport)
  // One standing task owns the client's reader/writer loops and the parent pipe
  // ends. `client.run()` waits for both internal tasks to stop before exiting,
  // so closing the pipes in `defer` never races a pending read/write (which can
  // hang on Windows). On eager close or server EOF, close stdin and give the
  // server a short grace window to exit before escalating to `process.cancel()`.
  // When the outer `group` itself is cancelled, it cancels `process` directly,
  // so skip the grace wait after closing the pipes.
  group.spawn_bg(no_wait=true, allow_failure=true, () => {
    {
      defer {
        stdin_writer.close()
        stdout_reader.close()
      }
      client.run()
    }
    let exited = @async.with_timeout_opt(StdinEofGraceMs, () => {
      ignore(process.wait()) catch {
        _ => ()
      }
    })
    if exited is None {
      process.cancel()
    }
  })
  let mcp_client = @mcp.McpClient(client)
  errdefer mcp_client.close()
  let init = @async.with_timeout(handshake_timeout_ms) <| () => {
    let discovered = @async.with_timeout_opt(
      (handshake_timeout_ms / 4).min(1000),
      () => mcp_client.discover(client_name~, client_version~),
    ) catch {
      @jsonrpc.Failed(code~, ..) as error => {
        if @wire.modern_error(code) {
          raise error
        }
        None
      }
      error => raise error
    }
    match discovered {
      Some(info) => info
      None => mcp_client.initialize(client_name~, client_version~)
    }
  }
  { client: mcp_client, init, }
}
