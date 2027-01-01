///|
async test "JSON retries report each attempt without changing the successful response" {
  @async.with_task_group() <| group => {
    guard bind_test_server(
        "local TCP bind unavailable; skipping attempt usage test",
      )
      is Some(server) else {
      return
    }
    let mut requests = 0
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever((_request, body, conn) => {
        ignore(body.read_all())
        requests += 1
        conn.send_response(200, "OK", extra_headers={
          "Content-Type": "application/json",
        })
        conn.write(
          match requests {
            1 =>
              (
                #|{"choices":[{"message":{"content":"discard"},"finish_reason":"insufficient_system_resource"}],"usage":{"prompt_tokens":100,"completion_tokens":10}}
              )
            2 =>
              (
                #|{"choices":[{"message":{"content":"done"},"finish_reason":"stop"}],"usage":{"prompt_tokens":100,"completion_tokens":20,"total_tokens":120}}
              )
            3 =>
              (
                #|{"choices":[{"message":{"content":"unknown"}}]}
              )
            4 =>
              (
                #|{"choices":[{"message":{"content":"zero"}}],"usage":{"prompt_tokens":0,"completion_tokens":0}}
              )
            _ =>
              (
                #|{"choices":[{"message":{"content":"discard"},"finish_reason":"length"}],"usage":{"total_tokens":7}}
              )
          },
        )
      })
    }
    let client = retry_client(
      "http://127.0.0.1:\{server.addr.port()}/chat/completions",
      attempts=2,
    )
    let reports : Array[Int32?] = []
    let on_attempt_usage : (@deepseek.Usage?) -> Unit = usage => {
      reports.push(usage.map(u => u.total_tokens))
    }
    let messages = [@deepseek.ChatMessage(User, content=[Text("hello")])]
    let response = client.chat(messages, on_attempt_usage~)
    assert_eq(reports, [Some(110), Some(120)])
    assert_eq(response.content, "done")
    assert_eq(response.usage.total_tokens, 120)
    assert_eq(client.chat(messages, on_attempt_usage~).content, "unknown")
    assert_eq(client.chat(messages, on_attempt_usage~).content, "zero")
    try client.chat(messages, on_attempt_usage~) catch {
      error => assert_true("\{error}".contains("length"))
    } noraise {
      _ => fail("expected a length error")
    }
    assert_eq(requests, 5)
    assert_eq(reports, [Some(110), Some(120), None, Some(0), Some(7)])
  }
}

///|
async test "SSE reports the last valid snapshot at failure, never a later one" {
  @async.with_task_group() <| group => {
    guard bind_test_server(
        "local TCP bind unavailable; skipping attempt usage test",
      )
      is Some(server) else {
      return
    }
    let mut requests = 0
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever((_request, body, conn) => {
        ignore(body.read_all())
        requests += 1
        conn.send_response(200, "OK", extra_headers={
          "Content-Type": "text/event-stream",
        })
        conn.write(
          (
            #|data: {"choices":[],"usage":{"total_tokens":6}}
            #|
            #|data: {"choices":[],"usage":{"total_tokens":7}}
            #|
            #|data: {"choices":[],"usage":{"total_tokens":8,"prompt_cache_hit_tokens":-1}}
            #|
            #|data: {"choices":[{"delta":{"content":"discard"},"finish_reason":"aborted"}],"usage":{"total_tokens":"invalid"}}
            #|
            #|data: {"choices":[],"usage":{"total_tokens":999}}
            #|
            #|
          ),
        )
      })
    }
    let client = retry_client(
      "http://127.0.0.1:\{server.addr.port()}/chat/completions",
      attempts=2,
    )
    let reports : Array[Int32?] = []
    let deltas : Array[String] = []
    try
      client.chat(
        [ChatMessage(User, content=[Text("hello")])],
        on_attempt_usage=usage => reports.push(usage.map(u => u.total_tokens)),
        stream=StreamHandler(on_content_delta=delta => deltas.push(delta)),
      )
    catch {
      error => assert_true("\{error}".contains("finish_reason=aborted"))
    } noraise {
      _ => fail("expected an aborted completion")
    }
    assert_eq(requests, 1)
    assert_eq(deltas, [])
    assert_eq(reports, [Some(7)])
  }
}
