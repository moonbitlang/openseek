///|
fn tool(name : String) -> @openseek_protocol.McpTool {
  { name, description: "does \{name}", }
}

///|
test "an mcp_status survives the wire with every config and server state" {
  let status : @openseek_protocol.McpStatus = {
    configs: [
      { path: "/run/host-mcp.json", state: Loaded, },
      { path: "/home/.openseek/mcp.json", state: Loaded, },
      {
        path: "/project/mcp.json",
        state: Failed("configuration is missing an `mcpServers` object"),
      },
    ],
    servers: [
      {
        name: "playwright",
        transport: Stdio,
        target: "npx",
        state: Connected([tool("browser_click")]),
      },
      {
        name: "notes",
        transport: Stdio,
        target: "notes-mcp",
        state: Lost([tool("read")]),
      },
      { name: "quiet", transport: Stdio, target: "quiet", state: NoTools, },
      {
        name: "docs",
        transport: Http,
        target: "https://example.com/mcp",
        state: Failed("connection refused"),
      },
      { name: "lazy", transport: Stdio, target: "lazy", state: Idle, },
      {
        name: "auth",
        transport: Http,
        target: "https://example.com/auth",
        state: Connecting,
      },
    ],
  }
  let event : @openseek_protocol.Event = McpStatus(status~)
  guard @openseek_protocol.parse(event.to_json())
    is Some(McpStatus(status=decoded)) else {
    fail("mcp_status did not decode")
  }
  @debug.assert_eq(decoded, status)
  json_inspect(
    @openseek_protocol.Event::McpStatus(status={
      configs: [
        { path: "/a.json", state: Loaded, },
        { path: "/b.json", state: Failed("not JSON"), },
      ],
      servers: [
        {
          name: "docs",
          transport: Http,
          target: "https://example.com/mcp",
          state: Failed("connection refused"),
        },
      ],
    }).to_json(),
    content={
      "event": "mcp_status",
      "status": {
        "configs": [
          { "path": "/a.json", "state": "loaded" },
          { "path": "/b.json", "state": "failed", "error": "not JSON" },
        ],
        "servers": [
          {
            "name": "docs",
            "transport": "http",
            "target": "https://example.com/mcp",
            "state": "failed",
            "error": "connection refused",
          },
        ],
      },
    },
  )
}

///|
test "an engine without MCP configuration reports no configs and no servers" {
  let status : @openseek_protocol.McpStatus = { configs: [], servers: [], }
  let decoded : @openseek_protocol.McpStatus = @json.from_json(status.to_json())
  @debug.assert_eq(decoded, status)
  json_inspect(status.to_json(), content={ "configs": [], "servers": [] })
}

///|
test "a malformed MCP status is refused, not guessed" {
  fn refused(json : Json) -> Bool {
    let _ : @openseek_protocol.McpServerStatus = @json.from_json(json) catch {
      _ => return true
    }
    false
  }

  fn server(transport : String, state : Json) -> Json {
    guard state is Object(fields) else { return state }
    fields["name"] = "a"
    fields["transport"] = Json(transport)
    fields["target"] = "a"
    Json::object(fields)
  }

  // A server holding tools lists them; holding none is `no_tools`.
  assert_true(refused(server("stdio", { "state": "connected", "tools": [] })))
  assert_true(refused(server("stdio", { "state": "lost" })))
  assert_true(refused(server("stdio", { "state": "failed" })))
  assert_true(refused(server("stdio", { "state": "up" })))
  assert_true(refused(server("pipe", { "state": "idle" })))
  assert_false(refused(server("stdio", { "state": "idle" })))
  // A failed config carries its error.
  try {
    let _ : @openseek_protocol.McpConfigStatus = @json.from_json({
      "path": "/a.json",
      "state": "failed",
    })
  } catch {
    _ => ()
  } noraise {
    _ => fail("a failed config without an error decoded")
  }
  // An event whose status does not decode is not an event.
  assert_true(
    @openseek_protocol.parse({
      "event": "mcp_status",
      "status": { "configs": [] },
    })
    is None,
  )
}

///|
test "a legacy skipped server decodes alongside connected servers" {
  guard @openseek_protocol.parse({
      "event": "mcp_status",
      "status": {
        "configs": [{ "path": "/a.json", "state": "loaded" }],
        "servers": [
          {
            "name": "playwright",
            "transport": "stdio",
            "target": "npx",
            "state": "connected",
            "tools": [{ "name": "browser_click", "description": "click" }],
          },
          {
            "name": "late",
            "transport": "stdio",
            "target": "late",
            "state": "skipped",
          },
        ],
      },
    })
    is Some(McpStatus(status~)) else {
    fail("legacy mcp_status with skipped server should still decode")
  }
  assert_eq(status.configs.length(), 1)
  assert_true(
    status.servers
    is [
      {
        name: "playwright",
        state: Connected([{ name: "browser_click", .. }]),
        ..
      },
      { name: "late", state: Failed(_), .. },
    ],
  )
}
