///|
/// A canned DeepSeek `/v1/tools/fetch` response body with a title and Markdown.
fn sample_response_body() -> String {
  (
    {
      "title": "Example Article",
      "content": "# Example Article\n\nMoonBit is a fast language.",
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
async test "web_fetch executes end-to-end against a mock /v1/tools/fetch endpoint" {
  @async.with_task_group(group => {
    guard bind_test_server(
        "local TCP bind unavailable; skipping web_fetch test",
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
          assert_eq(request.path, "/v1/tools/fetch")
          conn.send_response(200, "OK", extra_headers={
            "Content-Type": "application/json",
          })
          conn.text.write(sample_response_body())
        },
        max_connections=4,
      )
    }
    let tool = @web_fetch.definition(
      api_key="test-key",
      fetch_url="http://127.0.0.1:\{server.local_addr().port}/v1/tools/fetch",
    )
    assert_eq(tool.name, "web_fetch")
    guard tool.execute is Async(execute) else {
      fail("expected async executor")
    }
    let action = execute({ "url": "https://example.com/article" })
    guard action is Respond(output) else { fail("expected Respond") }
    guard !output.is_error else { fail(output.content) }
    assert_eq(seen_auth, Some("Bearer test-key"))
    assert_true(seen_body.contains("\"url\":\"https://example.com/article\""))
    assert_true(output.content.contains("URL: https://example.com/article"))
    assert_true(output.content.contains("Title: Example Article"))
    assert_true(output.content.contains("# Example Article"))
    assert_true(output.content.contains("Cite this URL"))
    guard output.brief is Some(brief) else { fail("expected a brief") }
    assert_true(brief.contains("web_fetch"))
    assert_true(brief.contains("chars"))
  })
}

///|
async test "web_fetch surfaces a provider error as a recoverable tool error" {
  @async.with_task_group(group => {
    guard bind_test_server(
        "local TCP bind unavailable; skipping web_fetch test",
      )
      is Some(server) else {
      return
    }
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever(
        (_request, conn) => {
          let _ = conn.read_all()
          conn.send_response(403, "Forbidden", extra_headers={
            "Content-Type": "application/json",
          })
          conn.text.write(
            "{\"error\":{\"type\":\"forbidden\",\"message\":\"blocked by robots policy\"}}",
          )
        },
        max_connections=4,
      )
    }
    let tool = @web_fetch.definition(
      api_key="test-key",
      fetch_url="http://127.0.0.1:\{server.local_addr().port}/v1/deepseek/tools/fetch",
    )
    guard tool.execute is Async(execute) else {
      fail("expected async executor")
    }
    let action = execute({ "url": "https://example.com/private" })
    guard action is Respond(output) else { fail("expected Respond") }
    assert_true(output.is_error)
    assert_true(output.content.contains("403"))
    assert_true(output.content.contains("blocked by robots policy"))
  })
}

///|
async test "web_fetch rejects blank and non-http URLs locally" {
  guard @web_fetch.definition(api_key="k").execute is Async(execute) else {
    fail("expected async executor")
  }
  guard execute({ "url": "   " }) is Respond(blank) else {
    fail("expected Respond")
  }
  assert_true(blank.is_error)
  assert_true(blank.content.contains("non-empty string `url`"))
  guard execute({ "url": "file:///etc/passwd" }) is Respond(bad_scheme) else {
    fail("expected Respond")
  }
  assert_true(bad_scheme.is_error)
  assert_true(bad_scheme.content.contains("http://"))
}

///|
/// Live check against the real DeepSeek `/v1/tools/fetch` endpoint. Opt-in
/// like `web_search_test.mbt`: runs only when `DEEPSEEK` is exported.
async test "realworld web_fetch fetches a page through DeepSeek" {
  guard @env.get_env_var("DEEPSEEK") is Some(api_key) && api_key != "" else {
    println(
      "DEEPSEEK environment variable is not set or is empty; skipping realworld web_fetch test",
    )
    return
  }
  let tool = @web_fetch.definition(api_key~)
  guard tool.execute is Async(execute) else { fail("expected async executor") }
  let action = execute({ "url": "https://www.moonbitlang.com/" })
  guard action is Respond(output) else { fail("expected Respond") }
  guard !output.is_error else { fail(output.content) }
  assert_true(output.content.contains("URL: https://www.moonbitlang.com/"))
  guard output.brief is Some(brief) else { fail("expected a brief") }
  assert_true(brief.contains("web_fetch"))
}

///|
test "web_fetch definition exposes the expected name and schema shape" {
  let definition = @web_fetch.definition(api_key="k")
  assert_eq(definition.name, "web_fetch")
  assert_true(definition.is_concurrent_safe())
  assert_true(definition.is_program_callable())
  guard definition.schema is JsonSchema({ "required": ["url"], .. }) else {
    fail("expected url to be required")
  }
  guard definition.execute is Async(_) else {
    fail("expected an async executor")
  }
}
