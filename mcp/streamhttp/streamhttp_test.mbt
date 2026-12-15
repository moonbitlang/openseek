// End-to-end tests against a local mock MCP endpoint served by @http.Server:
// the full jsonrpc + mcp stack over real HTTP, exercising both response modes
// (single application/json body and an SSE event stream), session-id echoing,
// and the negotiated-protocol-version header.

///|
/// Bind a localhost mock server for one test, or report the skip and return
/// None where the sandbox forbids TCP binds.
async fn bind_test_server(skip_message : String) -> @http.Server? {
  let server = @http.Server(@socket.Addr::parse("127.0.0.1:0")) catch {
    error if "\{error}".contains("Operation not permitted") => {
      println(skip_message)
      return None
    }
    error => raise error
  }
  Some(server)
}

///|
/// Headers seen on the requests after initialization, for asserting that the
/// session id and protocol version are echoed.
struct SeenHeaders {
  mut session_id : String
  mut protocol_version : String
  mut accept : String
  mut deleted_session : String
  // A configured non-reserved extra, recorded on both request paths.
  mut post_authorization : String?
  mut delete_authorization : String?
}

///|
/// A mock MCP endpoint: `initialize` answered as a single JSON body carrying an
/// `Mcp-Session-Id` header; notifications answered 202; `tools/list` answered as
/// an SSE stream (one notification event, then the reply). Returns the endpoint
/// URL and the headers seen on the `tools/list` request.
async fn mock_mcp_endpoint(group : @async.TaskGroup) -> (String, SeenHeaders)? {
  guard bind_test_server("local TCP bind unavailable; skipping http mcp test")
    is Some(server) else {
    return None
  }
  let seen : SeenHeaders = {
    session_id: "",
    protocol_version: "",
    accept: "",
    deleted_session: "",
    post_authorization: None,
    delete_authorization: None,
  }
  group.spawn_bg(no_wait=true, allow_failure=true) <| () => {
    server.run_forever(
      (request, conn) => {
        let text = conn.text.read_all()
        if request.meth is Delete {
          for key, value in request.headers {
            if key == "mcp-session-id" {
              seen.deleted_session = value
            }
            if key == "authorization" {
              seen.delete_authorization = Some(value)
            }
          }
          conn.send_response(200, "OK")
          return
        }
        let message = @json.parse(text) catch { _ => null }
        match message {
          { "method": "server/discover", .. } =>
            conn.send_response(400, "Bad Request")
          { "method": "initialize", "id": id, .. } => {
            let reply : Json = {
              "jsonrpc": "2.0",
              "id": id,
              "result": {
                "protocolVersion": "2025-11-25",
                "serverInfo": { "name": "http-mock", "version": "1.0" },
              },
            }
            conn.send_response(200, "OK", extra_headers={
              "Content-Type": "application/json",
              "Mcp-Session-Id": "session-123",
            })
            conn.text.write(reply.stringify())
          }
          { "method": "tools/list", "id": id, .. } => {
            for key, value in request.headers {
              match key.0.to_lower() {
                "mcp-session-id" => seen.session_id = value
                "mcp-protocol-version" => seen.protocol_version = value
                "accept" => seen.accept = value
                "authorization" => seen.post_authorization = Some(value)
                _ => ()
              }
            }
            conn.send_response(200, "OK", extra_headers={
              "Content-Type": "text/event-stream",
            })
            // A notification event before the reply, framed with lone CRs (the
            // third terminator SSE permits), then the reply as a CRLF-framed
            // multi-line data event.
            conn.text.write(
              "event: message\rdata: {\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{}}\r\r",
            )
            conn.flush_partial_data()
            // Split at a token boundary: SSE joins the lines with a newline,
            // which JSON tolerates only between tokens. The reply is spelled
            // out here rather than built and stringified, because the split is
            // the point of the test.
            conn.text.write(
              "data: {\"jsonrpc\":\"2.0\",\"id\":\{id.stringify()},\r\ndata: \"result\":{\"tools\":[{\"name\":\"fetch\",\"description\":\"Fetch a URL\",\"inputSchema\":{\"type\":\"object\"}}]}}\r\n\r\n",
            )
            conn.flush_partial_data()
            // Hold the stream open past the reply: the client must release the
            // exchange (and answer promptly) instead of reading to EOF.
            @async.sleep(3000)
          }
          // A notification (e.g. notifications/initialized): accepted, no body.
          _ => conn.send_response(202, "Accepted")
        }
      },
      max_connections=8,
    )
  }
  Some(("http://127.0.0.1:\{server.local_addr().port}/mcp", seen))
}

///|
async test "http connect handshakes, lists tools over SSE, and echoes session headers" {
  @async.with_task_group() <| group => {
    guard mock_mcp_endpoint(group) is Some((url, seen)) else { return }
    // A configured extra must reach both paths, and a forged session id must
    // not displace the transport's own (`reserved_header`).
    let headers = Map([
      ("Authorization", "Bearer test-token"),
      ("mCp-SeSsIoN-iD", "forged"),
    ])
    let conn = connect_or_fail(group, url, headers~)
    assert_eq(conn.init().server_name, Some("http-mock"))
    assert_eq(conn.init().protocol_version, "2025-11-25")
    let tools = conn.client().list_tools()
    assert_eq(tools.length(), 1)
    assert_eq(tools[0].name, "fetch")
    // The post-initialize request carried the session and version headers.
    assert_eq(seen.session_id, "session-123")
    assert_eq(seen.protocol_version, "2025-11-25")
    assert_true(seen.accept.contains("text/event-stream"))
    // The configured non-reserved extra reached the POST, and the reserved one
    // did not displace the session id the server assigned.
    assert_eq(seen.post_authorization, Some("Bearer test-token"))
    conn.shutdown()
    // Mutating the caller's map after shutdown must not affect teardown DELETE.
    headers.clear()
    // Shutdown releases the server session with a best-effort DELETE.
    for _ in 0..<100 {
      if seen.deleted_session != "" {
        break
      }
      @async.sleep(20)
    }
    assert_eq(seen.deleted_session, "session-123")
    // The same merge policy ran for the teardown DELETE.
    assert_eq(seen.delete_authorization, Some("Bearer test-token"))
  }
}

///|
async test "http connect raises for an unreachable endpoint" {
  @async.with_task_group() <| group => {
    try
      @streamhttp.connect(
        group,
        // A localhost port from the dynamic range with nothing listening.
        url="http://127.0.0.1:1/mcp",
        client_name="openseek",
        client_version="0.1",
        handshake_timeout_ms=3000,
      )
    catch {
      _ => ()
    } noraise {
      _ => fail("expect http connect to raise for an unavailable endpoint")
    }
  }
}

///|
/// Regression guard for the send-serialization deadlock: a server-initiated
/// `ping` arriving mid-SSE-stream must be answerable while that stream is still
/// open (each POST runs on its own task), and the original request completes
/// after the server sees the pong.
async test "a server ping mid-stream is answered while the stream is open" {
  @async.with_task_group() <| group => {
    guard bind_test_server("local TCP bind unavailable; skipping ping test")
      is Some(server) else {
      return
    }
    // The pong POST arrives on a separate connection; hand it to the stream
    // handler through a queue.
    let pongs : @async.Queue[Json] = Queue(kind=Unbounded)
    group.spawn_bg(no_wait=true, allow_failure=true) <| () => {
      server.run_forever(
        (_request, conn) => {
          let message = @json.parse(conn.text.read_all()) catch { _ => null }
          match message {
            { "method": "server/discover", .. } =>
              conn.send_response(400, "Bad Request")
            { "method": "initialize", "id": id, .. } =>
              answer_initialize(conn, id)
            { "method": "tools/list", "id": id, .. } => {
              conn.send_response(200, "OK", extra_headers={
                "Content-Type": "text/event-stream",
              })
              // Ask the client for a ping mid-stream and WAIT for its pong
              // before answering the request — the old inline-SSE design
              // deadlocked exactly here.
              conn.text.write(
                "data: {\"jsonrpc\":\"2.0\",\"id\":\"srv-ping\",\"method\":\"ping\"}\n\n",
              )
              conn.flush_partial_data()
              let pong = pongs.get()
              assert_true(pong is { "id": "srv-ping", "result": _, .. })
              let reply : Json = {
                "jsonrpc": "2.0",
                "id": id,
                "result": { "tools": [{ "name": "late" }] },
              }
              conn.text.write("data: \{reply.stringify()}\n\n")
            }
            // The pong (a response, no method) — route it to the stream handler.
            { "id": "srv-ping", .. } => {
              pongs.put(message)
              conn.send_response(202, "Accepted")
            }
            _ => conn.send_response(202, "Accepted")
          }
        },
        max_connections=8,
      )
    }
    let conn = connect_or_fail(
      group,
      "http://127.0.0.1:\{server.local_addr().port}/mcp",
    )
    let tools = @async.with_timeout_opt(10000, () => conn.client().list_tools())
    guard tools is Some(tools) else {
      fail("tools/list deadlocked behind the mid-stream ping")
    }
    assert_eq(tools[0].name, "late")
    conn.shutdown()
  }
}

///|
/// A failed POST (HTTP 500) fails the pending request fast via a synthesized
/// JSON-RPC error instead of leaving it to an outer timeout.
async test "an http error fails the request fast" {
  @async.with_task_group() <| group => {
    guard bind_test_server("local TCP bind unavailable; skipping error test")
      is Some(server) else {
      return
    }
    group.spawn_bg(no_wait=true, allow_failure=true) <| () => {
      server.run_forever(
        (_request, conn) => {
          let message = @json.parse(conn.text.read_all()) catch { _ => null }
          match message {
            { "method": "server/discover", .. } =>
              conn.send_response(400, "Bad Request")
            { "method": "initialize", "id": id, .. } =>
              answer_initialize(conn, id)
            { "method": "tools/list", .. } => {
              conn.send_response(500, "Internal Server Error", extra_headers={
                "Content-Type": "text/plain",
              })
              conn.text.write("boom")
            }
            _ => conn.send_response(202, "Accepted")
          }
        },
        max_connections=8,
      )
    }
    let conn = connect_or_fail(
      group,
      "http://127.0.0.1:\{server.local_addr().port}/mcp",
    )
    // Bounded well below any outer timeout: the failure must arrive promptly.
    let outcome = @async.with_timeout_opt(5000, () => {
      try {
        conn.client().list_tools() |> ignore
        "no error raised"
      } catch {
        @jsonrpc.Failed(code~, message~, data=_) => "failed \{code}: \{message}"
        _ => "other error"
      }
    })
    guard outcome is Some(outcome) else { fail("request did not fail fast") }
    assert_true(outcome.contains("failed -32000"))
    assert_true(outcome.contains("HTTP 500"))
    conn.shutdown()
  }
}

///|
/// A server that forgets the legacy session answers 404 to every later
/// request, and nothing reinitializes it: the request fails with the reason,
/// and the connection ends so its owner can report the server as lost. The
/// session is already gone, so closing sends no DELETE.
async test "an expired legacy session fails the request and ends the connection" {
  @async.with_task_group() <| group => {
    guard bind_test_server("local TCP bind unavailable; skipping expiry test")
      is Some(server) else {
      return
    }
    let mut deleted = false
    group.spawn_bg(no_wait=true, allow_failure=true) <| () => {
      server.run_forever(
        (request, conn) => {
          if request.meth is Delete {
            deleted = true
            conn.send_response(200, "OK")
            return
          }
          let message = @json.parse(conn.text.read_all()) catch { _ => null }
          match message {
            { "method": "server/discover", .. } =>
              conn.send_response(400, "Bad Request")
            { "method": "initialize", "id": id, .. } => {
              let reply : Json = {
                "jsonrpc": "2.0",
                "id": id,
                "result": { "protocolVersion": "2025-11-25" },
              }
              conn.send_response(200, "OK", extra_headers={
                "Content-Type": "application/json",
                "Mcp-Session-Id": "session-123",
              })
              conn.text.write(reply.stringify())
            }
            { "method": "tools/list", .. } =>
              conn.send_response(404, "Not Found")
            _ => conn.send_response(202, "Accepted")
          }
        },
        max_connections=8,
      )
    }
    let conn = connect_or_fail(
      group,
      "http://127.0.0.1:\{server.local_addr().port}/mcp",
    )
    let client = conn.client()
    let closed : @async.Queue[Unit] = Queue(kind=Unbounded)
    client.set_close_handler(() => {
      ignore(closed.try_put(()) catch { _ => false })
    })
    let outcome = @async.with_timeout_opt(5000, () => {
      try {
        client.list_tools() |> ignore
        "no error raised"
      } catch {
        @jsonrpc.Failed(message~, ..) => message
        _ => "other error"
      }
    })
    guard outcome is Some(outcome) else { fail("request did not fail fast") }
    assert_true(outcome.contains("session expired"))
    @async.with_timeout(5000, () => closed.get())
    assert_true(client.is_closed())
    assert_false(deleted)
    conn.shutdown()
  }
}

///|
/// Regression guard for the lifecycle ordering race: with detached per-POST
/// tasks, `tools/list` must still reach the server only after the
/// `notifications/initialized` POST has completed — even when the server is
/// slow to process that notification.
async test "tools/list waits for the initialized notification to complete" {
  @async.with_task_group() <| group => {
    guard bind_test_server("local TCP bind unavailable; skipping ordering test")
      is Some(server) else {
      return
    }
    let mut initialized_done : Bool = false
    let mut list_saw_initialized : Bool = false
    group.spawn_bg(no_wait=true, allow_failure=true) <| () => {
      server.run_forever(
        (_request, conn) => {
          let message = @json.parse(conn.text.read_all()) catch { _ => null }
          match message {
            { "method": "server/discover", .. } =>
              conn.send_response(400, "Bad Request")
            { "method": "initialize", "id": id, .. } =>
              answer_initialize(conn, id)
            { "method": "notifications/initialized", .. } => {
              // A slow lifecycle handler: without the transport's gate, the
              // detached tools/list POST overtakes this notification.
              @async.sleep(150)
              initialized_done = true
              conn.send_response(202, "Accepted")
            }
            { "method": "tools/list", "id": id, .. } => {
              list_saw_initialized = initialized_done
              let reply : Json = {
                "jsonrpc": "2.0",
                "id": id,
                "result": { "tools": [{ "name": "ordered" }] },
              }
              conn.send_response(200, "OK", extra_headers={
                "Content-Type": "application/json",
              })
              conn.text.write(reply.stringify())
            }
            _ => conn.send_response(202, "Accepted")
          }
        },
        max_connections=8,
      )
    }
    let conn = connect_or_fail(
      group,
      "http://127.0.0.1:\{server.local_addr().port}/mcp",
    )
    let tools = conn.client().list_tools()
    assert_eq(tools[0].name, "ordered")
    assert_true(list_saw_initialized)
    conn.shutdown()
  }
}

///|
/// Connect to a mock endpoint with the test defaults; a failure raises and so
/// fails the test. Every test but the unreachable-endpoint one wants exactly
/// this.
async fn connect_or_fail(
  group : @async.TaskGroup,
  url : String,
  headers~ : Map[String, String] = Map([]),
) -> @streamhttp.HttpConnection {
  @streamhttp.connect(
    group,
    url~,
    headers~,
    client_name="openseek",
    client_version="0.1",
    handshake_timeout_ms=10000,
  )
}

///|
/// Answer a handshake the way every mock here does: 200, JSON, the protocol
/// version the client asked for.
async fn answer_initialize(conn : @http.ServerConnection, id : Json) -> Unit {
  let reply : Json = {
    "jsonrpc": "2.0",
    "id": id,
    "result": { "protocolVersion": "2025-11-25" },
  }
  conn.send_response(200, "OK", extra_headers={
    "Content-Type": "application/json",
  })
  conn.text.write(reply.stringify())
}
