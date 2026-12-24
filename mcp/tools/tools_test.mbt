// Catalog tests: an in-process MCP server (over a queue transport) whose tools
// are discovered and called.

///|
struct FakeTransport {
  inbound : @async.Queue[Json]
  outbound : @async.Queue[Json]
}

///|
impl @jsonrpc.Transport for FakeTransport with fn send(self, message) {
  self.outbound.put(message)
}

///|
impl @jsonrpc.Transport for FakeTransport with fn recv(self) {
  Some(self.inbound.get()) catch {
    _ => None
  }
}

///|
fn ok(request : Json, result : Json) -> Json {
  let id = match request {
    { "id": id, .. } => id
    _ => null
  }
  { "jsonrpc": "2.0", "id": id, "result": result }
}

///|
/// A server that lists one `echo` tool and echoes a call's arguments back.
fn server_reply(request : Json) -> Json? {
  match request {
    { "method": "initialize", .. } =>
      Some(
        ok(request, {
          "protocolVersion": "2025-11-25",
          "serverInfo": { "name": "s", "version": "1" },
        }),
      )
    { "method": "tools/list", .. } =>
      Some(
        ok(request, {
          "tools": [
            {
              "name": "echo",
              "description": "Echoes",
              "inputSchema": {
                "type": "object",
                "properties": { "text": { "type": "string" } },
              },
              "outputSchema": {
                "type": "object",
                "properties": { "echo": { "type": "string" } },
              },
            },
          ],
        }),
      )
    {
      "method": "tools/call",
      "params": { "arguments": { "structured": structured, .. }, .. },
      ..
    } =>
      Some(
        ok(request, {
          "content": [{ "type": "text", "text": "status: ok" }],
          "structuredContent": structured,
        }),
      )
    { "method": "tools/call", .. } => {
      let args = match request {
        { "params": { "arguments": args, .. }, .. } => args
        _ => null
      }
      Some(
        ok(request, {
          "content": [{ "type": "text", "text": "echoed: \{args.stringify()}" }],
        }),
      )
    }
    _ => None
  }
}

///|
let test_png_base64 : String = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg=="

///|
/// `server_reply`, except that every `tools/call` answers with a caption, a PNG
/// image, and an SVG image the model cannot receive.
fn image_reply(request : Json) -> Json? {
  match request {
    { "method": "tools/call", .. } =>
      Some(
        ok(request, {
          "content": [
            { "type": "text", "text": "a screenshot" },
            {
              "type": "image",
              "data": test_png_base64,
              "mimeType": "image/png",
            },
            { "type": "image", "data": "PHN2Zy8+", "mimeType": "image/svg+xml" },
          ],
        }),
      )
    _ => server_reply(request)
  }
}

///|
fn wire(
  group : @async.TaskGroup,
  transport : FakeTransport,
  rpc : @jsonrpc.Client,
  reply? : (Json) -> Json?,
) -> Unit {
  group.spawn_bg(no_wait=true, allow_failure=true, () => rpc.run())
  group.spawn_bg(no_wait=true, allow_failure=true, () => {
    for ;; {
      let request = transport.outbound.get()
      let response = if reply is Some(reply) {
        reply(request)
      } else {
        server_reply(request)
      }
      if response is Some(response) {
        transport.inbound.put(response)
      }
    }
  })
}

///|
fn new_transport() -> FakeTransport {
  { inbound: Queue(kind=Unbounded), outbound: Queue(kind=Unbounded), }
}

///|
async test "discover keeps each tool under its own name with its schemas" {
  @async.with_task_group(group => {
    let transport = new_transport()
    let rpc = @jsonrpc.Client(transport)
    wire(group, transport, rpc)
    let tools = @tools.discover("srv", McpClient(rpc))
    assert_eq(tools.length(), 1)
    assert_eq(tools[0].name, "echo")
    assert_eq(tools[0].description, "Echoes")
    assert_true(tools[0].input_schema is { "type": "object", .. })
    assert_true(
      tools[0].output_schema is Some({ "properties": { "echo": _, .. }, .. }),
    )
  })
}

///|
async test "call_tool proxies tools/call and returns the result" {
  @async.with_task_group(group => {
    let transport = new_transport()
    let rpc = @jsonrpc.Client(transport)
    wire(group, transport, rpc)
    let output = @tools.call_tool(McpClient(rpc), "echo", { "text": "hi" })
    assert_false(output.is_error)
    assert_true(output.content.contains("echoed"))
    assert_true(output.content.contains("hi"))
  })
}

///|
async test "a structured result reaches scripts as data beside its text" {
  @async.with_task_group(group => {
    let transport = new_transport()
    let rpc = @jsonrpc.Client(transport)
    wire(group, transport, rpc)
    let structured : Json = { "repo": "alpha", "open": 7 }
    let output = @tools.call_tool(McpClient(rpc), "echo", {
      "structured": structured,
    })
    assert_eq(output.data, Some(structured))
    assert_eq(output.content, "status: ok")
  })
}

///|
async test "a large structured result fits beside the server text" {
  @async.with_task_group(group => {
    let transport = new_transport()
    let rpc = @jsonrpc.Client(transport)
    wire(group, transport, rpc)
    let structured : Json = { "blob": "x".repeat(40000) }
    let output = @tools.call_tool(McpClient(rpc), "echo", {
      "structured": structured,
    })
    assert_eq(output.data, Some(structured))
    assert_eq(output.content, "status: ok")
  })
}

///|
async test "a structured result over the reply budget keeps the server text" {
  @async.with_task_group(group => {
    let transport = new_transport()
    let rpc = @jsonrpc.Client(transport)
    wire(group, transport, rpc)
    let structured : Json = { "blob": "x".repeat(70000) }
    let output = @tools.call_tool(McpClient(rpc), "echo", {
      "structured": structured,
    })
    assert_true(output.data is None)
    assert_eq(output.content, "status: ok")
  })
}

///|
async test "call_tool returns image content as image input" {
  @async.with_task_group(group => {
    let transport = new_transport()
    let rpc = @jsonrpc.Client(transport)
    wire(group, transport, rpc, reply=image_reply)
    let output = @tools.call_tool(McpClient(rpc), "echo", {})
    assert_false(output.is_error)
    assert_eq(
      output.content,
      "a screenshot\n[image image/svg+xml not attached: expected PNG, JPEG, GIF, or WebP image bytes]",
    )
    assert_eq(output.images.length(), 1)
    assert_eq(output.images[0].media_type, "image/png")
    assert_eq(
      output.images[0],
      @protocol.Image::from_base64(media_type="image/png", test_png_base64),
    )
  })
}

///|
/// A server that handshakes but never answers tools/list is skipped at the
/// discovery deadline instead of hanging the script that reached it.
async test "connect times out discovery on a wedged server" {
  @async.with_task_group(group => {
    let script =
      #|read _
      #|printf '{"jsonrpc":"2.0","id":1,"error":{"code":-32601,"message":"legacy"}}\n'
      #|read _
      #|printf '{"jsonrpc":"2.0","id":2,"result":{"protocolVersion":"2025-11-25"}}\n'
      #|sleep 30
    let servers = [
      @config.Stdio(name="w", command="sh", args=["-c", script], env=Map([])),
    ]
    let entries = connect_all(
      group,
      servers,
      client_name="openseek",
      client_version="0.1",
      discovery_timeout_ms=800,
    )
    assert_true(entries is [{ connection: Failed(_), tools: [], .. }])
  })
}

///|
async test "a server that cannot start is recorded as failed" {
  @async.with_task_group(group => {
    let servers = [
      @config.Stdio(
        name="bad",
        command="openseek-no-such-mcp-server-xyz",
        args=[],
        env=Map([]),
      ),
    ]
    let entries = connect_all(
      group,
      servers,
      client_name="openseek",
      client_version="0.1",
    )
    assert_true(entries is [{ connection: Failed(_), tools: [], .. }])
    let output = entries[0].call("anything", {})
    assert_true(output.is_error)
    assert_true(output.content.contains("`bad` is unavailable"))
  })
}

///|
/// The MCP host's reply to `request`, sent as a script sends it.
async fn post_host(host : @mcphost.Service, request : Json) -> Json {
  guard @json.parse(host.env()["OPENSEEK_MCP"])
    is { "url": String(url), "token": String(token), .. } else {
    fail("missing MCP host handoff")
  }
  let (response, body) = @http.post_text(url, request.stringify(), headers={
    "Authorization": "Bearer \{token}",
  })
  assert_eq(response.code, 200)
  body.json()
}

///|
/// Answer one mock-endpoint request with a JSON-RPC success body.
async fn respond_json(
  conn : @http.ServerConnection,
  id : Json,
  result : Json,
) -> Unit {
  let reply : Json = { "jsonrpc": "2.0", "id": id, "result": result }
  conn.send_response(200, "OK", extra_headers={
    "Content-Type": "application/json",
  })
  conn.text.write(reply.stringify())
}

///|
/// End-to-end over HTTP: a `Server` connects a configured Http server (a local
/// mock MCP endpoint), discovers its tool, and a call is proxied as a live
/// tools/call through the Streamable HTTP transport, directly and through the
/// MCP host.
async test "connect reaches an HTTP server's tools directly and through the MCP host" {
  @async.with_task_group() <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0")) catch {
      error if "\{error}".contains("Operation not permitted") => {
        println("local TCP bind unavailable; skipping http bridge test")
        return
      }
      error => raise error
    }
    group.spawn_bg(no_wait=true, allow_failure=true) <| () => {
      server.run_forever(
        (_request, conn) => {
          let message = @json.parse(conn.text.read_all()) catch { _ => null }
          let id = match message {
            { "id": id, .. } => id
            _ => null
          }
          match message {
            { "method": "server/discover", .. } =>
              conn.send_response(400, "Bad Request")
            { "method": "initialize", .. } =>
              respond_json(conn, id, { "protocolVersion": "2025-11-25" })
            { "method": "tools/list", .. } =>
              respond_json(conn, id, {
                "tools": [
                  {
                    "name": "ping",
                    "description": "Ping",
                    "inputSchema": { "type": "object" },
                  },
                  // Oversized in every server-supplied part.
                  {
                    "name": "big",
                    "description": "d".repeat(2000),
                    "inputSchema": [1, 2],
                    "outputSchema": {
                      "type": "object",
                      "properties": { "x": { "enum": ["y".repeat(20000)] } },
                    },
                  },
                ],
              })
            {
              "method": "tools/call",
              "params": {
                "name": "ping",
                "arguments": { "fail": true, .. },
                ..
              },
              ..
            } =>
              respond_json(conn, id, {
                "content": [{ "type": "text", "text": "ping failed" }],
                "isError": true,
              })
            { "method": "tools/call", "params": { "name": "ping", .. }, .. } =>
              respond_json(conn, id, {
                "content": [{ "type": "text", "text": "pong" }],
              })
            _ => conn.send_response(202, "Accepted")
          }
        },
        max_connections=8,
      )
    }
    let servers = [
      @config.Http(
        headers_helper=None,
        oauth=None,
        name="remote",
        url="http://127.0.0.1:\{server.local_addr().port}/mcp",
        headers=Map([]),
      ),
    ]
    let configured = servers.map(server => {
      @tools.Server(group, server, client_name="openseek", client_version="0.1")
    })
    guard configured is [connecting] else { fail("expected one server") }
    let remote = connecting.settled()
    assert_eq([ for tool in remote.tools => tool.name ], ["ping", "big"])
    // The catalog caps what the server supplied, so any item fits a reply.
    guard @tools.catalog_items(configured)
      is [
        { "server": "remote", .. } as server_item,
        { "server": "remote", "tool": { "name": "ping", .. }, .. },
        { "server": "remote", "tool": big, .. },
      ] else {
      fail("expected the server, then its tools")
    }
    assert_false(server_item is { "error": _, .. })
    let open : Json = { "type": "object" }
    guard big
      is { "description": String(description), "input_schema": input, .. } else {
      fail("expected a tool record")
    }
    assert_eq(description.char_length(), 1025)
    assert_eq(input, open)
    assert_false(big is { "output_schema": _, .. })
    let output = remote.call("ping", Json::empty_object())
    assert_false(output.is_error)
    assert_eq(output.content, "pong")
    let missing = remote.call("pong", Json::empty_object())
    assert_true(missing.is_error)
    assert_true(missing.content.contains("has no tool `pong`"))
    // Through the real MCP host: a call to the server, and to one that is not
    // configured.
    let host = @mcphost.Service::start(group, configured)
    let requests : Array[(Json, Json)] = [
      (
        {
          "version": 1,
          "call": { "server": "remote", "tool": "ping", "arguments": {} },
        },
        { "version": 1, "content": "pong", "is_error": false },
      ),
      (
        {
          "version": 1,
          "call": {
            "server": "remote",
            "tool": "ping",
            "arguments": { "fail": true },
          },
        },
        { "version": 1, "content": "ping failed", "is_error": true },
      ),
    ]
    for (request, expected) in requests {
      assert_eq(post_host(host, request), expected)
    }
    assert_true(
      post_host(host, {
        "version": 1,
        "call": { "server": "other", "tool": "ping", "arguments": {} },
      })
      is { "is_error": true, .. },
    )
  }
}

///|
/// Beside the tools, a `Server` keeps what connecting each server came to, and
/// a live connection goes on saying whether it is still there.
async test "connect keeps what each server came to, and a live one reports its loss" {
  @async.with_task_group(group => {
    // Offers one tool, then exits a moment later.
    let brief =
      #|read _
      #|printf '{"jsonrpc":"2.0","id":1,"error":{"code":-32601,"message":"legacy"}}\n'
      #|read _
      #|printf '{"jsonrpc":"2.0","id":2,"result":{"protocolVersion":"2025-11-25"}}\n'
      #|read _
      #|read _
      #|printf '{"jsonrpc":"2.0","id":3,"result":{"tools":[{"name":"ping"}]}}\n'
      #|sleep 1
    let empty =
      #|read _
      #|printf '{"jsonrpc":"2.0","id":1,"error":{"code":-32601,"message":"legacy"}}\n'
      #|read _
      #|printf '{"jsonrpc":"2.0","id":2,"result":{"protocolVersion":"2025-11-25"}}\n'
      #|read _
      #|read _
      #|printf '{"jsonrpc":"2.0","id":3,"result":{"tools":[]}}\n'
      #|sleep 5
    let wedged =
      #|read _
      #|printf '{"jsonrpc":"2.0","id":1,"error":{"code":-32601,"message":"legacy"}}\n'
      #|read _
      #|printf '{"jsonrpc":"2.0","id":2,"result":{"protocolVersion":"2025-11-25"}}\n'
      #|sleep 30
    fn sh(name : String, script : String) -> @config.McpServer {
      Stdio(name~, command="sh", args=["-c", script], env=Map([]))
    }

    let entries = connect_all(
      group,
      [
        sh("brief", brief),
        sh("empty", empty),
        sh("wedged", wedged),
        Stdio(
          name="bad",
          command="openseek-no-such-mcp-server-xyz",
          args=[],
          env=Map([]),
        ),
      ],
      client_name="openseek",
      client_version="0.1",
      discovery_timeout_ms=800,
    )
    guard entries is [brief, empty, wedged, bad] else {
      fail("expected one entry per configured server, in order")
    }
    if brief.connection is Failed(_) {
      // Spawning is forbidden in this sandbox: skip.
      println("skipped: cannot spawn sh")
      return
    }
    guard brief.connection is Live(client) else {
      fail("a server that offered a tool should be live")
    }
    assert_eq([ for tool in brief.tools => tool.name ], ["ping"])
    assert_eq(brief.server.name(), "brief")
    assert_true(empty.connection is NoTools)
    assert_true(empty.tools.is_empty())
    assert_true(wedged.connection is Failed("timed out listing its tools"))
    assert_true(bad.connection is Failed(_))
    assert_true(bad.tools.is_empty())
    // The server exits on its own, and the client reports the loss when it
    // happens.
    @async.with_timeout(10000, () => client.wait_closed())
    assert_true(client.is_closed())
  })
}

///|
/// Start connecting `servers` and wait for every one to settle.
async fn connect_all(
  group : @async.TaskGroup,
  servers : Array[@config.McpServer],
  client_name~ : String,
  client_version~ : String,
  workspace_root? : String,
  discovery_timeout_ms? : Int32,
) -> Array[@tools.ServerEntry] {
  let entries : Array[@tools.ServerEntry] = []
  for
    server in servers.map(server => {
      @tools.Server(
        group,
        server,
        client_name~,
        client_version~,
        workspace_root?,
        discovery_timeout_ms?,
      )
    }) {
    entries.push(server.settled())
  }
  entries
}

///|
/// A configured server whose spawn fails, once it has settled.
async fn unavailable(group : @async.TaskGroup) -> Array[@tools.Server] {
  let configs : Array[@config.McpServer] = [
    Stdio(
      name="bad",
      command="openseek-no-such-mcp-server-xyz",
      args=[],
      env=Map([]),
    ),
  ]
  let servers = configs.map(server => {
    @tools.Server(group, server, client_name="openseek", client_version="0.1")
  })
  for server in servers {
    ignore(server.settled())
  }
  servers
}

///|
async test "the catalog lists an unavailable server with its error and no tools" {
  @async.with_task_group(group => {
    let items = @tools.catalog_items(unavailable(group))
    assert_true(
      items is [{ "server": "bad", "error": String(_), .. } as item] &&
      !(item is { "tool": _, .. }),
    )
  })
}

///|
async test "a call or search before a server settles gets the real result, and a server that never settles a bounded error" {
  @async.with_timeout(10000, () => {
    @async.with_task_group() <| group => {
      let server = @http.Server(@socket.Addr::parse("127.0.0.1:0")) catch {
        error if "\{error}".contains("Operation not permitted") => {
          println("local TCP bind unavailable; skipping deferred connect test")
          return
        }
        error => raise error
      }
      // `slow`'s handshake waits here until the test lets it through; `stuck`
      // never gets an answer.
      let gate : @async.Queue[Unit] = Queue(kind=Unbounded)
      let never : @async.Queue[Unit] = Queue(kind=Unbounded)
      group.spawn_bg(no_wait=true, allow_failure=true) <| () => {
        server.run_forever(
          (request, conn) => {
            let message = @json.parse(conn.text.read_all()) catch { _ => null }
            if request.path == "/stuck" {
              never.get()
            }
            let id = match message {
              { "id": id, .. } => id
              _ => null
            }
            match message {
              { "method": "server/discover", .. } =>
                conn.send_response(400, "Bad Request")
              { "method": "initialize", .. } => {
                gate.get()
                respond_json(conn, id, { "protocolVersion": "2025-11-25" })
              }
              { "method": "tools/list", .. } =>
                respond_json(conn, id, {
                  "tools": [
                    { "name": "ping", "inputSchema": { "type": "object" } },
                  ],
                })
              { "method": "tools/call", .. } =>
                respond_json(conn, id, {
                  "content": [{ "type": "text", "text": "pong" }],
                })
              _ => conn.send_response(202, "Accepted")
            }
          },
          max_connections=8,
        )
      }
      let base = "http://127.0.0.1:\{server.local_addr().port}"
      let configs : Array[@config.McpServer] = [
        Http(
          name="slow",
          url="\{base}/slow",
          headers=Map([]),
          headers_helper=None,
          oauth=None,
        ),
        Http(
          name="stuck",
          url="\{base}/stuck",
          headers=Map([]),
          headers_helper=None,
          oauth=None,
        ),
      ]
      let servers = configs.map(server => {
        @tools.Server(
          group,
          server,
          client_name="openseek",
          client_version="0.1",
        )
      })
      guard servers is [slow, stuck] else { fail("expected two servers") }
      let host = @mcphost.Service::start(group, servers)
      // A script's call and search scoped to `slow`, both sent before it
      // settles.
      let called = group.spawn(() => {
        post_host(host, {
          "version": 1,
          "call": { "server": "slow", "tool": "ping", "arguments": {} },
        })
      })
      let searched = group.spawn(() => {
        post_host(host, { "version": 1, "list": { "server": "slow" } })
      })
      @async.sleep(200)
      assert_true(slow.try_wait() is None)
      gate.put(())
      assert_eq(called.wait(), {
        "version": 1,
        "content": "pong",
        "is_error": false,
      })
      // The search waited for `slow` alone: it lists `slow`'s tools while
      // `stuck` is still connecting.
      guard searched.wait()
        is {
          "data": {
            "items": [
              { "server": "slow", .. } as listed,
              { "server": "slow", "tool": { "name": "ping", .. }, .. },
              { "server": "stuck", "error": String(_), .. },
            ],
            ..
          },
          ..
        } &&
        !(listed is { "error": _, .. }) else {
        fail("expected `slow`'s tools and `stuck` unavailable")
      }
      // A server that never settles ends a call's and a search's wait at
      // their bounds.
      let late = stuck.call("ping", {}, wait_ms=100)
      assert_true(late.is_error)
      @tools.settle(servers, timeout_ms=100)
      assert_true(stuck.try_wait() is None)
      group.return_immediately()
    }
  })
}

///|
async test "a script that stops mid-call cancels the call on its server" {
  @async.with_timeout(10000, () => {
    @async.with_task_group() <| group => {
      let server = @http.Server(@socket.Addr::parse("127.0.0.1:0")) catch {
        error if "\{error}".contains("Operation not permitted") => {
          println("local TCP bind unavailable; skipping cancellation test")
          return
        }
        error => raise error
      }
      // Over Streamable HTTP, a cancelled call aborts its POST, which the
      // server sees as its event stream failing.
      let aborted : @async.Queue[Unit] = Queue(kind=Unbounded)
      group.spawn_bg(no_wait=true, allow_failure=true) <| () => {
        server.run_forever(
          (_request, conn) => {
            let message = @json.parse(conn.text.read_all()) catch { _ => null }
            let id = match message {
              { "id": id, .. } => id
              _ => null
            }
            match message {
              { "method": "server/discover", .. } =>
                respond_json(conn, id, {
                  "resultType": "complete",
                  "supportedVersions": ["2026-07-28"],
                  "_meta": {
                    "io.modelcontextprotocol/serverInfo": {
                      "name": "test",
                      "version": "1",
                    },
                  },
                  "capabilities": { "tools": {} },
                })
              { "method": "tools/list", .. } =>
                respond_json(conn, id, {
                  "tools": [
                    { "name": "hang", "inputSchema": { "type": "object" } },
                  ],
                })
              // Never answered: keep-alives until the client goes away.
              { "method": "tools/call", .. } => {
                conn.send_response(200, "OK", extra_headers={
                  "Content-Type": "text/event-stream",
                })
                try {
                  for ;; {
                    conn.text.write(": waiting\n\n")
                    @async.sleep(20)
                  }
                } catch {
                  _ => aborted.put(())
                }
              }
              _ => conn.send_response(202, "Accepted")
            }
          },
          max_connections=8,
        )
      }
      let configs : Array[@config.McpServer] = [
        Http(
          name="slow",
          url="http://127.0.0.1:\{server.local_addr().port}/mcp",
          headers=Map([]),
          headers_helper=None,
          oauth=None,
        ),
      ]
      let servers = configs.map(server => {
        @tools.Server(
          group,
          server,
          client_name="openseek",
          client_version="0.1",
        )
      })
      let host = @mcphost.Service::start(group, servers)
      // The script stops while its call runs, which closes its connection.
      let stopped = @async.with_timeout_opt(500, () => {
        post_host(host, {
          "version": 1,
          "call": { "server": "slow", "tool": "hang", "arguments": {} },
        })
      })
      assert_true(stopped is None)
      aborted.get()
      group.return_immediately()
    }
  })
}

///|
async test "describe returns uncapped input_schema and instructions without waiting on other servers" {
  @async.with_timeout(10000, () => {
    @async.with_task_group() <| group => {
      let server = @http.Server(@socket.Addr::parse("127.0.0.1:0")) catch {
        error if "\{error}".contains("Operation not permitted") => {
          println("local TCP bind unavailable; skipping describe test")
          return
        }
        error => raise error
      }
      let big_desc = "Detailed documentation. ".repeat(100)
      let big_prop_desc = "y".repeat(20_000)
      let big_input : Json = {
        "type": "object",
        "properties": {
          "payload": { "type": "string", "description": big_prop_desc },
        },
        "required": ["payload"],
      }
      let big_output : Json = {
        "type": "object",
        "properties": { "result": { "type": "string" } },
      }
      group.spawn_bg(no_wait=true, allow_failure=true) <| () => {
        server.run_forever(
          (request, conn) => {
            if request.path == "/stuck" {
              @async.sleep(60000)
              return
            }
            let message = @json.parse(conn.text.read_all()) catch { _ => null }
            let id = match message {
              { "id": id, .. } => id
              _ => null
            }
            match message {
              { "method": "server/discover", .. } =>
                respond_json(conn, id, {
                  "resultType": "complete",
                  "supportedVersions": ["2026-07-28"],
                  "_meta": {
                    "io.modelcontextprotocol/serverInfo": {
                      "name": "big",
                      "version": "1",
                    },
                  },
                  "instructions": "Prefer minimal output.",
                  "capabilities": { "tools": {} },
                })
              { "method": "tools/list", .. } =>
                respond_json(conn, id, {
                  "tools": [
                    {
                      "name": "huge_tool",
                      "description": big_desc,
                      "inputSchema": big_input,
                      "outputSchema": big_output,
                    },
                  ],
                })
              _ => conn.send_response(202, "Accepted")
            }
          },
          max_connections=8,
        )
      }
      let base = "http://127.0.0.1:\{server.local_addr().port}"
      let configs : Array[@config.McpServer] = [
        Http(
          name="big",
          url="\{base}/mcp",
          headers=Map([]),
          headers_helper=None,
          oauth=None,
        ),
        Http(
          name="stuck",
          url="\{base}/stuck",
          headers=Map([]),
          headers_helper=None,
          oauth=None,
        ),
      ]
      let servers = configs.map(cfg => {
        @tools.Server(group, cfg, client_name="openseek", client_version="0.1")
      })
      let host = @mcphost.Service::start(group, servers)
      // Cold describe settles only `big`, never waiting on `stuck`.
      let described = post_host(host, {
        "version": 1,
        "describe": { "server": "big", "tool": "huge_tool" },
      })
      guard described
        is {
          "is_error": false,
          "data": {
            "server": "big",
            "instructions": "Prefer minimal output.",
            "tool": {
              "name": "huge_tool",
              "description": String(desc),
              "input_schema": input_schema,
              ..
            } as tool_json,
            ..
          },
          ..
        } else {
        fail("expected describe result, got: \{described.stringify()}")
      }
      assert_eq(desc, big_desc)
      assert_eq(input_schema, big_input)
      // `describe` omits output_schema by design.
      assert_false(tool_json is { "output_schema": _, .. })
      // `stuck` was never started by describing `big`.
      assert_false(servers[1].started())
      // Unknown tool returns an explicit error.
      let missing_tool = post_host(host, {
        "version": 1,
        "describe": { "server": "big", "tool": "nope" },
      })
      assert_true(
        missing_tool is { "is_error": true, "content": String(msg), .. } &&
        msg.contains("has no tool `nope`"),
      )
      // Unknown server lists configured servers.
      let missing_server = post_host(host, {
        "version": 1,
        "describe": { "server": "other", "tool": "huge_tool" },
      })
      assert_true(
        missing_server is { "is_error": true, "content": String(msg), .. } &&
        msg.contains("`big`") &&
        msg.contains("`stuck`"),
      )
      group.return_immediately()
    }
  })
}
