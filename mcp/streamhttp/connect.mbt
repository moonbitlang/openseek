// Connect to a remote MCP server over Streamable HTTP.

///|
/// The default handshake deadline, matching the stdio transport's.
const DefaultHandshakeTimeoutMs : Int32 = 30000

///|
/// A live Streamable HTTP MCP connection: the initialized client. Its
/// reader/writer tasks run on the task group passed to `connect`; the
/// connection is torn down when that group ends, or eagerly via `shutdown`.
struct HttpConnection {
  client : @mcp.McpClient
  init : @mcp.InitializeResult
}

///|
/// The initialized MCP client to issue `list_tools` / `call_tool` against.
pub fn HttpConnection::client(self : HttpConnection) -> @mcp.McpClient {
  self.client
}

///|
/// What discovery or legacy initialization reported.
pub fn HttpConnection::init(self : HttpConnection) -> @mcp.InitializeResult {
  self.init
}

///|
/// Tear the connection down eagerly: close the client and its transport
/// (cancelling any in-flight exchange); the reader/writer tasks end on their
/// own once their queues close. Idempotent.
pub fn HttpConnection::shutdown(self : HttpConnection) -> Unit {
  self.client.close()
}

///|
/// Wire a Streamable HTTP transport for the MCP endpoint at `url` to a JSON-RPC
/// client (reader and writer tasks on `group`), prefer stateless discovery and
/// fall back only when the endpoint identifies itself as legacy, under
/// `handshake_timeout_ms`, and return the initialized connection. Raises when
/// the endpoint is unreachable, answers with an error, or the handshake fails
/// or times out (`@async.TimeoutError`), closing the transport in every failure
/// case. `headers` (e.g. `Authorization`) go on every request.
pub async fn connect(
  group : @async.TaskGroup,
  url~ : String,
  headers~ : Map[String, String] = Map([]),
  client_name~ : String,
  client_version~ : String,
  handshake_timeout_ms~ : Int32 = DefaultHandshakeTimeoutMs,
) -> HttpConnection {
  let transport = HttpTransport::HttpTransport(url, extra_headers=headers)
  let client = @jsonrpc.Client(transport)
  // Run the transport's exchange supervisor beside `client.run()` in one
  // connection task group: when `client.run()` exits (eager `close()` or
  // server-side close), `conn` cancels `transport.run_forever()` and all of its
  // in-flight POST exchanges, then releases any legacy session via DELETE.
  group.spawn_bg(no_wait=true, allow_failure=true, () => {
    @async.with_task_group(conn => {
      conn.spawn_bg(no_wait=true, allow_failure=true, () => {
        transport.run_forever()
      })
      client.run()
    })
    transport.close_session()
  })
  let mcp_client = @mcp.McpClient(client, list_before_call=true)
  errdefer mcp_client.close()
  let init = @async.with_timeout(handshake_timeout_ms, () => {
    mcp_client.discover(client_name~, client_version~) catch {
      @jsonrpc.Failed(..) as error => {
        if !transport.legacy_probe {
          raise error
        }
        mcp_client.initialize(client_name~, client_version~)
      }
      error => raise error
    }
  })
  { client: mcp_client, init, }
}
