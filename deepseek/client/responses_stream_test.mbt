///|
fn make_oauth_test_jwt(account_id : String, plan~ : String) -> String {
  fn b64url(text : String) -> String {
    let encoded = @base64.encode(@utf8.encode(text), padding=false)
    let out = StringBuilder()
    for ch in encoded {
      out.write_char(
        match ch {
          '+' => '-'
          '/' => '_'
          ch => ch
        },
      )
    }
    out.to_string()
  }

  let payload : Json = {
    "https://api.openai.com/auth": {
      "chatgpt_account_id": account_id,
      "chatgpt_plan_type": plan,
    },
    "email": "dev@example.com",
  }
  let header = b64url("{\"alg\":\"RS256\",\"typ\":\"JWT\"}")
  let body = b64url(payload.stringify())
  "\{header}.\{body}.sig"
}

///|
async test "openai oauth responses stream decodes text, reasoning, tool calls, usage, and 401 refresh" {
  guard bind_test_server("local TCP bind unavailable; skipping responses test")
    is Some(server) else {
    return
  }
  let tmp_dir = @fs.tmpdir(prefix="openseek-responses-client-")
  defer (@fs.rmdir(tmp_dir, recursive=true) catch { _ => () })
  let store_path = @path.Path(tmp_dir).join("openai-oauth.json").to_string()

  let initial_jwt = make_oauth_test_jwt("acct-resp-1", plan="plus")
  let refreshed_jwt = make_oauth_test_jwt("acct-resp-1", plan="pro")
  let now_ms = @async.now()
  @openai_oauth.save_credentials(path=store_path, {
    access_token: initial_jwt,
    refresh_token: "rt-1",
    expires_at_ms: now_ms + 3_600_000L,
    account_id: "acct-resp-1",
    email: Some("dev@example.com"),
    plan_type: Some("pro"),
  })

  let refresh_count = Ref(0)
  let response_calls = Ref(0)
  let saw_image = Ref(false)

  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      server.run_forever((req, body, conn) => {
        if req.path == "/oauth/token" {
          let form = body.read_all().text()
          assert_true(form.contains("grant_type=refresh_token"))
          refresh_count.val += 1
          let payload : Json = {
            "access_token": refreshed_jwt,
            "refresh_token": "rt-2",
            "expires_in": 7200,
          }
          conn.send_response(200, "OK", extra_headers={
            "Content-Type": "application/json",
          })
          conn.write(payload.stringify())
          conn.end_response()
        } else if req.path == "/backend-api/codex/responses" {
          response_calls.val += 1
          let req_text = body.read_all().text()
          assert_true(req_text.contains("\"store\":false"))
          assert_true(req_text.contains("\"stream\":true"))
          assert_false(req_text.contains("\"max_tokens\""))
          assert_false(req_text.contains("\"max_output_tokens\""))
          assert_eq(req.headers.get("chatgpt-account-id"), Some("acct-resp-1"))
          assert_eq(
            req.headers.get("openai-beta"),
            Some("responses=experimental"),
          )
          assert_eq(req.headers.get("originator"), Some("openseek"))
          assert_eq(req.headers.get("accept"), Some("text/event-stream"))
          if req_text.contains("\"input_image\"") {
            saw_image.val = true
          }
          let auth = req.headers.get("authorization").unwrap_or("")
          if response_calls.val == 1 && auth == "Bearer \{initial_jwt}" {
            // Reject first call with 401 to verify automatic refresh + retry.
            conn.send_response(401, "Unauthorized", extra_headers={
              "Content-Type": "application/json",
            })
            conn.write("{\"error\":{\"message\":\"expired\"}}")
            conn.end_response()
            return
          }
          assert_eq(auth, "Bearer \{refreshed_jwt}")
          conn.send_response(200, "OK", extra_headers={
            "Content-Type": "text/event-stream",
          })
          conn.write(
            "event: response.reasoning_summary_text.delta\n" +
            "data: {\"type\":\"response.reasoning_summary_text.delta\",\"delta\":\"Planning...\"}\n\n",
          )
          conn.write(
            "event: response.output_text.delta\n" +
            "data: {\"type\":\"response.output_text.delta\",\"delta\":\"Hello \"}\n\n",
          )
          conn.write(
            "event: response.output_text.delta\n" +
            "data: {\"type\":\"response.output_text.delta\",\"delta\":\"world\"}\n\n",
          )
          conn.write(
            "event: response.output_item.added\n" +
            "data: {\"type\":\"response.output_item.added\",\"output_index\":1,\"item\":{\"id\":\"fc_1\",\"type\":\"function_call\",\"call_id\":\"call_abc\",\"name\":\"read_file\",\"arguments\":\"\"}}\n\n",
          )
          conn.write(
            "event: response.function_call_arguments.delta\n" +
            "data: {\"type\":\"response.function_call_arguments.delta\",\"item_id\":\"fc_1\",\"output_index\":1,\"delta\":\"{\\\"path\\\":\"}\n\n",
          )
          conn.write(
            "event: response.function_call_arguments.delta\n" +
            "data: {\"type\":\"response.function_call_arguments.delta\",\"item_id\":\"fc_1\",\"output_index\":1,\"delta\":\"\\\"a.mbt\\\"}\"}\n\n",
          )
          conn.write(
            "event: response.output_item.done\n" +
            "data: {\"type\":\"response.output_item.done\",\"output_index\":1,\"item\":{\"id\":\"fc_1\",\"type\":\"function_call\",\"call_id\":\"call_abc\",\"name\":\"read_file\",\"arguments\":\"{\\\"path\\\":\\\"a.mbt\\\"}\"}}\n\n",
          )
          conn.write(
            "event: response.completed\n" +
            "data: {\"type\":\"response.completed\",\"response\":{\"status\":\"completed\",\"usage\":{\"input_tokens\":100,\"output_tokens\":25,\"total_tokens\":125,\"input_tokens_details\":{\"cached_tokens\":40}}}}\n\n",
          )
          conn.end_response()
        } else {
          conn.send_response(404, "Not Found")
          conn.end_response()
        }
      })
    })

    let base_url = "http://127.0.0.1:\{server.addr.port()}"
    let config : @openai_oauth.Config = {
      ..@openai_oauth.Config::default(),
      token_url: "\{base_url}/oauth/token",
      models_url: "\{base_url}/backend-api/codex/models",
    }
    let client = @client.Client(
      auth=OpenAIOAuth(store_path~, config~),
      model=Custom("gpt-6.2-sol", context_window=500_000),
      api_url="\{base_url}/backend-api/codex/responses",
      thinking=High,
    )
    assert_true(client.supports_image_input())

    let streamed_text = StringBuilder()
    let streamed_reasoning = StringBuilder()
    let resp = client.chat(
      [
        ChatMessage(System, content=[Text("System prompt")]),
        ChatMessage(User, content=[
          Text("Inspect image"),
          ImageUrl(url="data:image/png;base64,iVBORw0KGgo="),
        ]),
      ],
      tools=[
        ToolDefinition("read_file", "Read a file", {
          "type": "object",
          "properties": { "path": { "type": "string" } },
        }),
      ],
      max_tokens=1024,
      stream=StreamHandler(
        on_content_delta=delta => streamed_text.write_string(delta),
        on_reasoning_delta=delta => streamed_reasoning.write_string(delta),
      ),
    )

    assert_true(saw_image.val)
    assert_eq(refresh_count.val, 1)
    assert_eq(response_calls.val, 2)
    assert_eq(streamed_text.to_string(), "Hello world")
    assert_eq(streamed_reasoning.to_string(), "Planning...")
    assert_eq(resp.content, "Hello world")
    assert_eq(resp.reasoning_content, "Planning...")
    assert_eq(resp.tool_calls.length(), 1)
    assert_eq(resp.tool_calls[0].id, "call_abc")
    assert_eq(resp.tool_calls[0].name, "read_file")
    assert_eq(resp.tool_calls[0].arguments, "{\"path\":\"a.mbt\"}")
    assert_eq(resp.usage.prompt_tokens, 100)
    assert_eq(resp.usage.completion_tokens, 25)
    assert_eq(resp.usage.total_tokens, 125)
    assert_eq(resp.usage.prompt_cache_hit_tokens, 40)
    assert_eq(resp.usage.prompt_cache_miss_tokens, 60)

    // Non-streaming chat(stream=None) also uses Responses SSE cleanly.
    let non_stream_resp = client.chat([
      ChatMessage(User, content=[Text("Quick title")]),
    ])
    assert_eq(non_stream_resp.content, "Hello world")
    assert_eq(response_calls.val, 3)
  })
}
