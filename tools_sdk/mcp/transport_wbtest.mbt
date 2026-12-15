///|
async test "missing malformed and incompatible capabilities fail before I/O" {
  environment.acquire()
  defer environment.release()
  let previous = @env.get_env_var("OPENSEEK_MCP")
  defer (match previous {
    Some(value) => @env.set_env_var("OPENSEEK_MCP", value)
    None => @env.unset_env_var("OPENSEEK_MCP")
  })
  async fn handoff_error(raw : String?) -> Error {
    match raw {
      Some(value) => @env.set_env_var("OPENSEEK_MCP", value)
      None => @env.unset_env_var("OPENSEEK_MCP")
    }
    try call("github", "search_issues", {}) catch {
      error => error
    } noraise {
      _ => fail("expected a handoff error")
    }
  }

  assert_true(handoff_error(None) is TransportError::NoHost(Mcp))
  assert_true(handoff_error(Some("not JSON")) is @json.ParseError::_)
  assert_true(handoff_error(Some("{}")) is @json.JsonDecodeError(_))
  let incompatible = "{\"version\":2,\"url\":\"http://localhost\",\"token\":\"secret\"}"
  assert_true(handoff_error(Some(incompatible)) is @json.JsonDecodeError(_))
  let unavailable = handoff_error(Some("{\"version\":1,\"available\":false}"))
  assert_true(unavailable is TransportError::NoHost(Mcp))
  assert_eq(
    "\{unavailable}",
    "TransportError: No MCP host: this run has no MCP servers configured.",
  )
}

///|
test "tool errors remain values, absent data stays absent, images decode in order" {
  let result : Reply = @json.from_json({
    "version": 1,
    "content": "invalid",
    "is_error": true,
  })
  assert_true(result.is_error)
  assert_eq(result.content, "invalid")
  assert_true(result.data is None)
  assert_eq(result.images, [])
  let result : Reply = @json.from_json({
    "version": 1,
    "content": "shot",
    "is_error": false,
    "data": { "ok": true },
    "images": ["/tmp/a.png", "/tmp/b.png"],
  })
  assert_false(result.is_error)
  assert_true(result.data is Some({ "ok": true, .. }))
  assert_eq(result.images, ["/tmp/a.png", "/tmp/b.png"])
}

///|
test "invalid response envelopes raise JSON decoding errors" {
  for
    json in [
      ({ "version": 2, "content": "ok", "is_error": false } : Json),
      { "version": 1, "content": "ok", "is_error": "false" },
      { "version": 1, "is_error": false },
      { "version": 1, "content": "ok", "is_error": false, "images": "a.png" },
      { "version": 1, "content": "ok", "is_error": false, "images": [1] },
    ] {
    try (@json.from_json(json) : Reply) catch {
      @json.JsonDecodeError((path, _)) =>
        assert_eq(
          path.to_string().has_prefix("/images"),
          json is { "images": _, .. },
        )
    } noraise {
      _ => fail("expected an invalid response for \{json.stringify()}")
    }
  }
}

///|
async test "HTTP failures are not retried" {
  @async.with_task_group(group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    defer server.close()
    let seen = Ref(0)
    let worker = group.spawn(no_wait=true, () => {
      server.run_forever((_, conn) => {
        defer conn.close()
        seen.val += 1
        conn.send_response(503, "Unavailable")
        conn.text.write("not JSON")
        conn.end_response()
      })
    })
    defer {
      worker.cancel()
      @async.protect_from_cancel(() => worker.wait() catch { _ => () })
    }
    try
      post(
        {},
        url="http://127.0.0.1:\{server.local_addr().port}/call",
        token="test-capability",
      )
    catch {
      TransportError::HttpStatus(503) => ()
      error => raise error
    } noraise {
      _ => fail("expected HTTP 503")
    }
    assert_eq(seen.val, 1)
  })
}

///|
async test "caller cancellation is not converted to a transport failure" {
  @async.with_task_group(group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    defer server.close()
    let worker = group.spawn(no_wait=true, () => {
      server.run_forever((_, conn) => {
        defer conn.close()
        conn.send_response(200, "OK")
        conn.text.write("{")
        conn.flush_partial_data()
        @async.sleep(60000)
      })
    })
    defer {
      worker.cancel()
      @async.protect_from_cancel(() => worker.wait() catch { _ => () })
    }
    let timed_out = try {
      ignore(
        @async.with_timeout(50, () => {
          post(
            {},
            url="http://127.0.0.1:\{server.local_addr().port}/call",
            token="test-capability",
          )
        }),
      )
      false
    } catch {
      @async.TimeoutError => true
      error => raise error
    }
    assert_true(timed_out)
  })
}

///|
test "request shapes match the MCP host's v1 wire" {
  assert_eq(
    encode(
      Call(server="github", tool="search_issues", arguments={ "q": "bug" }),
    ),
    {
      "version": 1,
      "call": {
        "server": "github",
        "tool": "search_issues",
        "arguments": { "q": "bug" },
      },
    },
  )
  assert_eq(encode(List(cursor=None, snapshot=None, server=None)), {
    "version": 1,
    "list": {},
  })
  assert_eq(encode(List(cursor=None, snapshot=None, server=Some("github"))), {
    "version": 1,
    "list": { "server": "github" },
  })
  assert_eq(encode(List(cursor=Some(12), snapshot=Some(3), server=None)), {
    "version": 1,
    "list": { "cursor": 12, "snapshot": 3 },
  })
}
