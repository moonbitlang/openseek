///|
async test "missing malformed and incompatible capabilities fail before I/O" {
  let previous = @env.get_env_var("OPENSEEK_PTC")
  defer (match previous {
    Some(value) => @env.set_env_var("OPENSEEK_PTC", value)
    None => @env.unset_env_var("OPENSEEK_PTC")
  })
  async fn handoff_error(raw : String?) -> Error {
    match raw {
      Some(value) => @env.set_env_var("OPENSEEK_PTC", value)
      None => @env.unset_env_var("OPENSEEK_PTC")
    }
    try call("web_search", {}) catch {
      error => error
    } noraise {
      _ => fail("expected a handoff error")
    }
  }

  assert_true(handoff_error(None) is TransportError::NoHost(Ptc))
  assert_true(handoff_error(Some("not JSON")) is @json.ParseError::_)
  assert_true(handoff_error(Some("{}")) is @json.JsonDecodeError(_))
  let incompatible = "{\"version\":2,\"url\":\"http://localhost\",\"token\":\"secret\"}"
  assert_true(handoff_error(Some(incompatible)) is @json.JsonDecodeError(_))
  let unavailable = handoff_error(Some("{\"version\":1,\"available\":false}"))
  assert_true(unavailable is TransportError::NoHost(Ptc))
  assert_eq(
    "\{unavailable}",
    "TransportError: No PTC host. Run with mbtx(ptc=true).",
  )
}

///|
test "tool errors remain values and absent data stays absent" {
  let result = decode_result({
    "version": 1,
    "content": "invalid edit",
    "is_error": true,
  })
  assert_true(result.is_error)
  assert_eq(result.content, "invalid edit")
  assert_true(result.data is None)
  let result = decode_result({
    "version": 1,
    "content": "ok",
    "is_error": false,
    "data": {
      "sources": [{ "url": "https://example.com" }],
      "truncated": false,
    },
  })
  assert_false(result.is_error)
  assert_true(
    result.data
    is Some({ "sources": [{ "url": "https://example.com", .. }], .. }),
  )
}

///|
test "invalid response envelopes raise JSON decoding errors" {
  for
    json in [
      ({ "version": 2, "content": "ok", "is_error": false } : Json),
      { "version": 1, "content": "ok", "is_error": "false" },
      { "version": 1, "is_error": false },
    ] {
    try decode_result(json) catch {
      @json.JsonDecodeError(_) => ()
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
      request(
        "edit",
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
          request(
            "web_search",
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
async test "approval calls wait beyond the ordinary client deadline" {
  @async.with_timeout(2000, () => {
    @async.with_task_group(group => {
      let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
      defer server.close()
      let worker = group.spawn(no_wait=true, () => {
        server.run_forever((_, conn) => {
          defer conn.close()
          @async.sleep(50)
          conn.send_response(200, "OK")
          conn.text.write_json(
            ({ "version": 1, "content": "approved", "is_error": false } : Json),
          )
          conn.end_response()
        })
      })
      defer {
        worker.cancel()
        @async.protect_from_cancel(() => worker.wait() catch { _ => () })
      }
      let result = request(
        "remove",
        {},
        url="http://127.0.0.1:\{server.local_addr().port}/call",
        token="token",
        wait_for_approval=true,
        timeout_ms=1,
      )
      assert_eq(result.content, "approved")
    })
  })
}

///|
test "old capabilities remain bounded and approval metadata names exact tools" {
  let old = @transport.Handoff::try_from_json({
    "version": 1,
    "url": "http://localhost/call",
    "token": "t",
  })
  guard old is Some(old) else { fail("expected a legacy handoff") }
  assert_true(old.approval_tools.is_empty())
  let handoff = @transport.Handoff::try_from_json({
    "version": 1,
    "url": "http://localhost/call",
    "token": "t",
    "approval_tools": ["write", "remove"],
  })
  guard handoff is Some(handoff) else {
    fail("expected a handoff with approval tools")
  }
  assert_eq(handoff.approval_tools, ["write", "remove"])
}
