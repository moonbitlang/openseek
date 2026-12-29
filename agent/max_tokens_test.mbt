///|
async test "main agent sets 128K max_tokens for DeepSeek models" {
  @async.with_task_group() <| group => {
    let seen_max_tokens : Array[Json?] = []
    guard serve_chat_completions(
        group,
        "local TCP bind unavailable; skipping DeepSeek max_tokens test",
        max_connections=2,
        (_request, body, conn) => {
          guard @json.parse(body) is Object(fields) else {
            fail("expected JSON object request body")
          }
          seen_max_tokens.push(fields.get("max_tokens"))
          conn.send_response(200, "OK", extra_headers={
            "Content-Type": "text/event-stream",
          })
          conn.text.write(
            "data: {\"choices\":[{\"delta\":{\"content\":\"ok\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n",
          )
        },
      )
      is Some(url) else {
      return
    }
    let cases : Array[(@deepseek.Model, @deepseek.ThinkingMode)] = [
      (Deepseek(V4Flash), High),
      (Deepseek(V4Pro), No),
    ]
    for index, entry in cases {
      let (model, thinking) = entry
      let _ = @agent.run_turn_in_scope(
        runtime=AgentRuntime(),
        scope=AgentTaskScope(group),
        client=Client(api_key="test-key", model~, api_url=url, thinking~),
        session=Session(SessionId("ds-max-tokens-\{index}"), system_prompt="s"),
        content=Content([Text("hi")]),
        append_item=(session, item) => session.append(item),
        max_steps=1,
      )
    }
    assert_eq(seen_max_tokens, [Some(Json(131_072)), Some(Json(131_072))])
  }
}

///|
async test "main agent omits max_tokens for non-DeepSeek models" {
  @async.with_task_group() <| group => {
    let seen_max_tokens : Array[Json?] = []
    guard serve_chat_completions(
        group,
        "local TCP bind unavailable; skipping non-DeepSeek max_tokens test",
        max_connections=3,
        (_request, body, conn) => {
          guard @json.parse(body) is Object(fields) else {
            fail("expected JSON object request body")
          }
          seen_max_tokens.push(fields.get("max_tokens"))
          conn.send_response(200, "OK", extra_headers={
            "Content-Type": "text/event-stream",
          })
          conn.text.write(
            "data: {\"choices\":[{\"delta\":{\"content\":\"ok\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n",
          )
        },
      )
      is Some(url) else {
      return
    }
    let models : Array[@deepseek.Model] = [
      Kimi(K27Code),
      Glm(G53),
      Custom("custom-model", context_window=128_000),
    ]
    for index, model in models {
      let _ = @agent.run_turn_in_scope(
        runtime=AgentRuntime(),
        scope=AgentTaskScope(group),
        client=Client(api_key="test-key", model~, api_url=url, thinking=High),
        session=Session(
          SessionId("non-ds-max-tokens-\{index}"),
          system_prompt="s",
        ),
        content=Content([Text("hi")]),
        append_item=(session, item) => session.append(item),
        max_steps=1,
      )
    }
    assert_eq(seen_max_tokens, [None, None, None])
  }
}
