// Connect to a remote MCP server over Streamable HTTP.

///|
/// The default handshake deadline, matching the stdio transport's.
const DefaultHandshakeTimeoutMs : Int32 = 30000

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
) -> @mcp.Connection {
  let transport = HttpTransport::HttpTransport(url, extra_headers=headers)
  let client = @jsonrpc.Client(transport)
  // `client.run()` drives `transport.run_forever()` alongside its reader and
  // writer tasks and cancels all three together on `close()`. Once `run()`
  // exits normally (eager `close()` or server-side close), release any legacy
  // session via DELETE; skip when the outer `group` itself is cancelled.
  group.spawn_bg(no_wait=true, allow_failure=true, () => {
    client.run()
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
  Connection(client=mcp_client, init~)
}
