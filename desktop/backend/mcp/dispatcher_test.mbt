///|
async test "direct dispatch uses the host identity and tool groups" {
  let dispatcher = @mcp.Dispatcher(test_tools(), version="direct-test")
  let initialized = dispatcher.dispatch(
    request(1, "initialize", { "protocolVersion": "2025-11-25" }),
    session="host-session",
  )
  assert_true(
    initialized
    is Some(
      { "result": { "serverInfo": { "version": "direct-test", .. }, .. }, .. },
    ),
  )
  let listed = dispatcher.dispatch(
    request(2, "tools/list", {}),
    session="host-session",
    groups=["browser"],
  )
  assert_true(
    listed
    is Some(
      { "result": { "tools": [{ "name": "browser_get_text", .. }], .. }, .. },
    ),
  )
  let called = dispatcher.dispatch(
    request(3, "tools/call", {
      "name": "browser_get_text",
      "arguments": { "session": "forged-session" },
    }),
    session="host-session",
    groups=["browser"],
  )
  assert_true(
    called
    is Some(
      {
        "result": {
          "content": [
            { "text": "host-session {\"session\":\"forged-session\"}", .. },
          ],
          "isError": false,
          ..
        },
        ..
      },
    ),
  )
  let excluded = dispatcher.dispatch(
    request(4, "tools/call", { "name": "echo" }),
    session="host-session",
    groups=["browser"],
  )
  assert_true(excluded is Some({ "error": { "code": -32602, .. }, .. }))
}

///|
struct TestLogHandler(Array[@xlog.Entry])

///|
impl @xlog.Handler for TestLogHandler with fn handle(
  self : TestLogHandler,
  entry : @xlog.Entry,
) -> Unit {
  self.0.push(entry)
}

///|
async test "tool errors use the host logger separately from JSON-RPC replies" {
  let entries : Array[@xlog.Entry] = []
  @xlog.global().set_handler(TestLogHandler(entries))
  defer @xlog.global().set_handler(@xlog.Stdout())
  let dispatcher = @mcp.Dispatcher(test_tools(), version="test")
  let response = dispatcher.dispatch(
    request(1, "tools/call", { "name": "broken" }),
    session="host-session",
  )
  assert_true(
    response
    is Some(
      {
        "id": 1,
        "result": {
          "content": [{ "text": "the page is gone; open it again", .. }],
          "isError": true,
          ..
        },
        ..
      },
    ),
  )
  assert_eq(entries.length(), 1)
  assert_true(entries[0].level is Warn)
  assert_true(entries[0].category is Some("mcp"))
  assert_eq(entries[0].fields.get("event"), Some(Json("mcp_tool_failed")))
  assert_eq(entries[0].fields.get("tool"), Some(Json("broken")))
  assert_eq(entries[0].fields.get("session"), Some(Json("host-session")))
  assert_eq(
    entries[0].fields.get("error"),
    Some(Json("the page is gone; open it again")),
  )
}

///|
async test "direct dispatch validates stateless metadata without HTTP headers" {
  let dispatcher = @mcp.Dispatcher([], version="test")
  let discovered = dispatcher.dispatch(
    request(1, "server/discover", stateless_params()),
    session="host-session",
  )
  assert_true(
    discovered is Some({ "result": { "resultType": "complete", .. }, .. }),
  )
  let unsupported = dispatcher.dispatch(
    request(2, "server/discover", stateless_params(version="2099-01-01")),
    session="host-session",
  )
  assert_true(unsupported is Some({ "error": { "code": -32022, .. }, .. }))
  let missing_capabilities = dispatcher.dispatch(
    request(3, "server/discover", {
      "_meta": { "io.modelcontextprotocol/protocolVersion": "2026-07-28" },
    }),
    session="host-session",
  )
  assert_true(
    missing_capabilities is Some({ "error": { "code": -32602, .. }, .. }),
  )
}
