///|
/// A canned DeepSeek `/v1/tools/search` response body with two sources: one
/// carrying a full LLM summary and RFC 3339 date, and one title-less URL.
fn sample_response_body() -> String {
  (
    {
      "results": [
        {
          "url": "https://example.com/a",
          "title": "Example A",
          "date": "2026-01-05T10:00:00+00:00",
          "summary": "MoonBit is a fast language.",
          "snippet": "Short snippet.",
          "rerank_score": 2.7,
          "authority": 3,
        },
        {
          "url": "https://example.org/b",
          "title": "",
          "summary": "",
          "snippet": "",
        },
      ],
    } : Json).stringify()
}

///|
/// Bind a localhost mock server for one test, or report the skip and return
/// `None` where the sandbox forbids TCP binds.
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
async test "web_search executes end-to-end against a mock /v1/tools/search endpoint" {
  @async.with_task_group(group => {
    guard bind_test_server(
        "local TCP bind unavailable; skipping web_search test",
      )
      is Some(server) else {
      return
    }
    let mut seen_body = ""
    let mut seen_auth : String? = None
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever(
        (request, conn) => {
          seen_auth = request.headers.get("authorization")
          seen_body = conn.text.read_all()
          assert_eq(request.path, "/v1/tools/search")
          conn.send_response(200, "OK", extra_headers={
            "Content-Type": "application/json",
          })
          conn.text.write(sample_response_body())
        },
        max_connections=4,
      )
    }
    let tool = @web_search.definition(
      api_key="test-key",
      search_url="http://127.0.0.1:\{server.local_addr().port}/v1/tools/search",
    )
    assert_eq(tool.name, "web_search")
    guard tool.execute is Async(execute) else {
      fail("expected async executor")
    }
    let action = execute({ "query": "moonbit language" })
    guard action is Respond(output) else { fail("expected Respond") }
    guard !output.is_error else { fail(output.content) }
    assert_eq(seen_auth, Some("Bearer test-key"))
    assert_true(seen_body.contains("\"query\":\"moonbit language\""))
    assert_true(seen_body.contains("\"count\":9"))
    assert_true(
      output.content.contains(
        "- [Example A](https://example.com/a) — MoonBit is a fast language. (2026-01-05T10:00:00+00:00)",
      ),
    )
    assert_true(
      output.content.contains("- [example.org](https://example.org/b)"),
    )
    assert_true(output.content.contains("Cite the relevant URLs"))
    guard output.brief is Some(brief) else { fail("expected a brief") }
    assert_true(brief.contains("web_search"))
  })
}

///|
async test "web_search surfaces a provider error as a recoverable tool error" {
  @async.with_task_group(group => {
    guard bind_test_server(
        "local TCP bind unavailable; skipping web_search test",
      )
      is Some(server) else {
      return
    }
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever(
        (_request, conn) => {
          let _ = conn.read_all()
          conn.send_response(401, "Unauthorized", extra_headers={
            "Content-Type": "application/json",
          })
          conn.text.write(
            "{\"error\":{\"type\":\"authentication_error\",\"message\":\"invalid api key\"}}",
          )
        },
        max_connections=4,
      )
    }
    let tool = @web_search.definition(
      api_key="bad-key",
      search_url="http://127.0.0.1:\{server.local_addr().port}/v1/deepseek/tools/search",
    )
    guard tool.execute is Async(execute) else {
      fail("expected async executor")
    }
    let action = execute({ "query": "moonbit language" })
    guard action is Respond(output) else { fail("expected Respond") }
    assert_true(output.is_error)
    assert_true(output.content.contains("401"))
    assert_true(output.content.contains("invalid api key"))
  })
}

///|
/// A provider that reflects the request key in its error body must not leak it
/// into the model-facing tool result.
async test "web_search redacts the request credential from a provider error body" {
  @async.with_task_group(group => {
    guard bind_test_server(
        "local TCP bind unavailable; skipping web_search test",
      )
      is Some(server) else {
      return
    }
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever(
        (request, conn) => {
          let _ = conn.read_all()
          let echoed = match request.headers.get("authorization") {
            Some(value) => value
            None => "missing"
          }
          conn.send_response(401, "Unauthorized", extra_headers={
            "Content-Type": "application/json",
          })
          conn.text.write(
            "{\"error\":{\"type\":\"authentication_error\",\"message\":\"invalid x-api-key: \{echoed}\"}}",
          )
        },
        max_connections=4,
      )
    }
    let tool = @web_search.definition(
      api_key="test-key",
      search_url="http://127.0.0.1:\{server.local_addr().port}/v1/tools/search",
    )
    guard tool.execute is Async(execute) else {
      fail("expected async executor")
    }
    let action = execute({ "query": "moonbit language" })
    guard action is Respond(output) else { fail("expected Respond") }
    assert_true(output.is_error)
    assert_true(output.content.contains("401"))
    assert_true(output.content.contains("[redacted]"))
    assert_false(output.content.contains("test-key"))
  })
}

///|
async test "web_search rejects blank and oversized queries locally" {
  guard @web_search.definition(api_key="k").execute is Async(execute) else {
    fail("expected async executor")
  }
  guard execute({ "query": "   " }) is Respond(blank) else {
    fail("expected Respond")
  }
  assert_true(blank.is_error)
  assert_true(blank.content.contains("non-empty string `query`"))
  // One past DeepSeek `/v1/tools/search`'s 128-character query cap.
  guard execute({ "query": Json("q".repeat(129)) }) is Respond(oversized) else {
    fail("expected Respond")
  }
  assert_true(oversized.is_error)
  assert_true(oversized.content.contains("exceeds"))
}

///|
/// Live check against the real DeepSeek `/v1/tools/search` endpoint. Opt-in
/// like `deepseek/client/client_realworld_test.mbt`: runs only when the
/// `DEEPSEEK` key is exported, prints a skip notice otherwise.
async test "realworld web_search performs a search against DeepSeek" {
  guard @env.get_env_var("DEEPSEEK") is Some(api_key) && api_key != "" else {
    println(
      "DEEPSEEK environment variable is not set or is empty; skipping realworld web_search test",
    )
    return
  }
  let tool = @web_search.definition(api_key~)
  guard tool.execute is Async(execute) else { fail("expected async executor") }
  let action = execute({ "query": "MoonBit programming language" })
  guard action is Respond(output) else { fail("expected Respond") }
  guard !output.is_error else { fail(output.content) }
  assert_true(output.content.contains("Sources:"))
  assert_true(output.content.contains("](https://"))
  guard output.brief is Some(brief) else { fail("expected a brief") }
  assert_true(brief.contains("web_search"))
  assert_true(brief.contains("source(s)"))
}

///|
/// Live auth-failure check: a bad key against the real endpoint must surface
/// as a recoverable tool error carrying the provider's message — never a
/// crash. Guarded on `DEEPSEEK` like the success test, so the offline suite
/// stays network-free.
async test "realworld web_search surfaces an auth failure from the live endpoint" {
  guard @env.get_env_var("DEEPSEEK") is Some(api_key) && api_key != "" else {
    println(
      "DEEPSEEK environment variable is not set or is empty; skipping realworld web_search auth test",
    )
    return
  }
  let tool = @web_search.definition(api_key="sk-invalid-key-for-realworld-test")
  guard tool.execute is Async(execute) else { fail("expected async executor") }
  let action = execute({ "query": "MoonBit" })
  guard action is Respond(output) else { fail("expected Respond") }
  assert_true(output.is_error)
  assert_true(output.content.contains("error: web_search failed"))
  guard output.brief is Some(brief) else { fail("expected a brief") }
  assert_true(brief.contains("(failed)"))
}

///|
test "web_search definition exposes the expected name and schema shape" {
  let definition = @web_search.definition(api_key="k")
  assert_eq(definition.name, "web_search")
  assert_true(definition.is_concurrent_safe())
  guard definition.schema is JsonSchema({ "required": ["query"], .. }) else {
    fail("expected query to be required")
  }
  guard definition.execute is Async(_) else {
    fail("expected an async executor")
  }
}
