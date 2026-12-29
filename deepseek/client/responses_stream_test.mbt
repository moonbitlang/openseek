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
  let now_ms = @env.now().reinterpret_as_int64()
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
          assert_eq(req.headers.get("originator"), Some("codex_cli_rs"))
          assert_eq(
            req.headers.get("user-agent"),
            Some("codex_cli_rs/\{@openai_oauth.DefaultClientVersion}"),
          )
          assert_eq(
            req.headers.get("version"),
            Some(@openai_oauth.DefaultClientVersion),
          )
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
      auth=OpenAIOAuth(store_path~, config~, supports_images=Some(true)),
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

///|
async test "openai oauth retries SSE 429 after response.created, sorts tool calls, preserves args, and rejects incomplete" {
  guard bind_test_server(
      "local TCP bind unavailable; skipping responses edge test",
    )
    is Some(server) else {
    return
  }
  let tmp_dir = @fs.tmpdir(prefix="openseek-responses-edges-")
  defer (@fs.rmdir(tmp_dir, recursive=true) catch { _ => () })
  let store_path = @path.Path(tmp_dir).join("openai-oauth.json").to_string()
  let jwt = make_oauth_test_jwt("acct-edge-1", plan="pro")
  @openai_oauth.save_credentials(path=store_path, {
    access_token: jwt,
    refresh_token: "rt-edge",
    expires_at_ms: @env.now().reinterpret_as_int64() + 3_600_000L,
    account_id: "acct-edge-1",
    email: Some("dev@example.com"),
    plan_type: Some("pro"),
  })
  // Cache two models: one text-only non-reasoning model, one reasoning model.
  let cache_json : Json = {
    "version": 1,
    "models": [
      {
        "slug": "text-only-basic",
        "display_name": "Text Only Basic",
        "supported_reasoning_levels": [],
        "supports_images": false,
      },
      {
        "slug": "reasoner-pro",
        "display_name": "Reasoner Pro",
        "supported_reasoning_levels": ["low", "medium", "high"],
        "supports_images": true,
      },
    ],
  }
  @fs.write_file(
    store_path + ".models.json",
    cache_json.stringify(),
    create_mode=CreateOrTruncate,
  )

  let call_num = Ref(0)
  let seen_bodies : Array[String] = []

  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      server.run_forever((req, body, conn) => {
        if req.path != "/backend-api/codex/responses" {
          conn.send_response(404, "Not Found")
          conn.end_response()
          return
        }
        call_num.val += 1
        seen_bodies.push(body.read_all().text())
        conn.send_response(200, "OK", extra_headers={
          "Content-Type": "text/event-stream",
        })
        if call_num.val == 1 {
          // Lifecycle frame followed by SSE rate_limit_exceeded without JSON type.
          conn.write(
            "event: response.created\n" +
            "data: {\"type\":\"response.created\",\"response\":{\"id\":\"r1\"}}\n\n",
          )
          conn.write(
            "event: error\n" +
            "data: {\"error\":{\"type\":\"rate_limit_exceeded\",\"message\":\"slow down\"}}\n\n",
          )
        } else if call_num.val == 2 {
          // Retry succeeds: out-of-order parallel tool calls, empty done arguments,
          // multi-part reasoning summary, and reconciled second tool call in completed.
          conn.write(
            "event: response.reasoning_summary_text.delta\n" +
            "data: {\"type\":\"response.reasoning_summary_text.delta\",\"summary_index\":0,\"delta\":\"Part 1\"}\n\n",
          )
          conn.write(
            "event: response.reasoning_summary_text.delta\n" +
            "data: {\"type\":\"response.reasoning_summary_text.delta\",\"summary_index\":1,\"delta\":\"Part 2\"}\n\n",
          )
          conn.write(
            "event: response.output_item.added\n" +
            "data: {\"type\":\"response.output_item.added\",\"output_index\":2,\"item\":{\"id\":\"fc_2\",\"type\":\"function_call\",\"call_id\":\"call_2\",\"name\":\"second_tool\",\"arguments\":\"\"}}\n\n",
          )
          conn.write(
            "event: response.function_call_arguments.delta\n" +
            "data: {\"type\":\"response.function_call_arguments.delta\",\"item_id\":\"fc_2\",\"output_index\":2,\"delta\":\"{\\\"n\\\":2}\"}\n\n",
          )
          // Empty arguments in output_item.done must NOT wipe streamed arguments.
          conn.write(
            "event: response.output_item.done\n" +
            "data: {\"type\":\"response.output_item.done\",\"output_index\":2,\"item\":{\"id\":\"fc_2\",\"type\":\"function_call\",\"call_id\":\"call_2\",\"name\":\"second_tool\",\"arguments\":\"\"}}\n\n",
          )
          // Streamed text followed by completed output must NOT duplicate text.
          conn.write(
            "event: response.output_text.delta\n" +
            "data: {\"type\":\"response.output_text.delta\",\"delta\":\"Done.\"}\n\n",
          )
          conn.write(
            "event: response.completed\n" +
            "data: {\"type\":\"response.completed\",\"response\":{\"status\":\"completed\",\"output\":[{\"id\":\"msg_0\",\"type\":\"message\",\"content\":[{\"type\":\"output_text\",\"text\":\"Done.\"}]},{\"id\":\"fc_1\",\"type\":\"function_call\",\"call_id\":\"call_1\",\"name\":\"first_tool\",\"arguments\":\"{\\\"n\\\":1}\"},{\"id\":\"fc_2\",\"type\":\"function_call\",\"call_id\":\"call_2\",\"name\":\"second_tool\",\"arguments\":\"\"}]}}\n\n",
          )
        } else if call_num.val == 3 {
          // response.done with status=incomplete must fail rather than return truncated text as success.
          conn.write(
            "event: response.output_text.delta\n" +
            "data: {\"type\":\"response.output_text.delta\",\"delta\":\"half\"}\n\n",
          )
          conn.write(
            "event: response.done\n" +
            "data: {\"type\":\"response.done\",\"response\":{\"status\":\"incomplete\",\"usage\":{\"input_tokens\":90,\"output_tokens\":17},\"incomplete_details\":{\"reason\":\"max_output_tokens\"}}}\n\n",
          )
        } else if call_num.val == 4 {
          // Flat `event: error` with invalid_request_error must fail immediately without retries.
          conn.write(
            "event: error\n" +
            "data: {\"type\":\"invalid_request_error\",\"message\":\"Invalid tool schema\"}\n\n",
          )
        } else if call_num.val == 5 {
          // Mixed delta + snapshot: msg_1 streams "First.", msg_2 only appears
          // in response.completed (" Second."); reasoning_text parts separate with \n\n.
          conn.write(
            "event: response.reasoning_text.delta\n" +
            "data: {\"type\":\"response.reasoning_text.delta\",\"item_id\":\"rs_0\",\"output_index\":0,\"content_index\":0,\"delta\":\"Step A\"}\n\n",
          )
          conn.write(
            "event: response.reasoning_text.delta\n" +
            "data: {\"type\":\"response.reasoning_text.delta\",\"item_id\":\"rs_0\",\"output_index\":0,\"content_index\":1,\"delta\":\"Step B\"}\n\n",
          )
          conn.write(
            "event: response.output_text.delta\n" +
            "data: {\"type\":\"response.output_text.delta\",\"item_id\":\"msg_1\",\"output_index\":1,\"content_index\":0,\"delta\":\"First.\"}\n\n",
          )
          conn.write(
            "event: response.completed\n" +
            "data: {\"type\":\"response.completed\",\"response\":{\"status\":\"completed\",\"output\":[{\"id\":\"msg_1\",\"type\":\"message\",\"content\":[{\"type\":\"output_text\",\"text\":\"First.\"}]},{\"id\":\"msg_2\",\"type\":\"message\",\"content\":[{\"type\":\"output_text\",\"text\":\" Second.\"}]}]}}\n\n",
          )
        } else {
          conn.write(
            "event: response.completed\n" +
            "data: {\"type\":\"response.completed\",\"response\":{\"status\":\"completed\",\"output\":[{\"id\":\"msg_ok\",\"type\":\"message\",\"content\":[{\"type\":\"output_text\",\"text\":\"ok\"}]}]}}\n\n",
          )
        }
        conn.end_response()
      })
    })

    let base_url = "http://127.0.0.1:\{server.addr.port()}"
    let config : @openai_oauth.Config = {
      ..@openai_oauth.Config::default(),
      token_url: "\{base_url}/oauth/token",
      models_url: "\{base_url}/backend-api/codex/models",
    }

    // 1. SSE 429 after response.created retries automatically; tool calls sorted & preserved.
    let reasoner = @client.Client(
      auth=OpenAIOAuth(store_path~, config~, supports_images=Some(true)),
      model=Custom("reasoner-pro", context_window=200_000),
      api_url="\{base_url}/backend-api/codex/responses",
      thinking=No,
      retry_attempts=3,
      retry_backoff_ms=10,
    )
    let resp = reasoner.chat(
      [ChatMessage(User, content=[Text("run tools")])],
      stream=StreamHandler(on_content_delta=_ => ()),
    )
    assert_eq(call_num.val, 2)
    assert_true(seen_bodies[0].contains("\"effort\":\"low\""))
    assert_eq(resp.content, "Done.")
    assert_eq(resp.reasoning_content, "Part 1\n\nPart 2")
    assert_eq(resp.tool_calls.length(), 2)
    assert_eq(resp.tool_calls[0].id, "call_1")
    assert_eq(resp.tool_calls[0].arguments, "{\"n\":1}")
    assert_eq(resp.tool_calls[1].id, "call_2")
    assert_eq(resp.tool_calls[1].arguments, "{\"n\":2}")

    // 2. response.incomplete raises an error instead of returning success.
    let reports : Array[Int32?] = []
    let incomplete : Result[@deepseek.ChatResponse, Error] = Ok(
      reasoner.chat(
        [ChatMessage(User, content=[Text("truncate")])],
        on_attempt_usage=usage => reports.push(usage.map(u => u.total_tokens)),
        stream=StreamHandler(on_content_delta=_ => ()),
      ),
    ) catch {
      err => Err(err)
    }
    assert_true(incomplete is Err(_))
    assert_eq(reports, [Some(107)])

    // 3. Flat `event: error` with invalid_request_error fails immediately (1 call, no retry).
    let calls_before_flat_err = call_num.val
    let flat_err : Result[@deepseek.ChatResponse, Error] = Ok(
      reasoner.chat(
        [ChatMessage(User, content=[Text("bad schema")])],
        stream=StreamHandler(on_content_delta=_ => ()),
      ),
    ) catch {
      err => Err(err)
    }
    assert_true(flat_err is Err(_))
    assert_eq(call_num.val, calls_before_flat_err + 1)

    // 4. Mixed delta + snapshot reconciles msg_2 without replaying msg_1's delta.
    let mixed_deltas : Array[String] = []
    let reasoning_resp = reasoner.chat(
      [ChatMessage(User, content=[Text("reasoning parts")])],
      stream=StreamHandler(on_content_delta=delta => mixed_deltas.push(delta)),
    )
    assert_eq(reasoning_resp.content, "First. Second.")
    assert_eq(mixed_deltas, ["First.", " Second."])
    assert_eq(reasoning_resp.reasoning_content, "Step A\n\nStep B")

    // 5. Text-only non-reasoning model rejects images and omits `reasoning`;
    //    unknown image capability (`None`) does not pre-reject image history.
    let basic = @client.Client(
      auth=OpenAIOAuth(store_path~, config~, supports_images=Some(false)),
      model=Custom("text-only-basic", context_window=128_000),
      api_url="\{base_url}/backend-api/codex/responses",
      thinking=High,
      reasoning_effort="low",
      retry_attempts=1,
    )
    assert_false(basic.supports_image_input())
    let img_rejected : Result[@deepseek.ChatResponse, Error] = Ok(
      basic.chat([
        ChatMessage(User, content=[ImageUrl(url="data:image/png;base64,AA==")]),
      ]),
    ) catch {
      err => Err(err)
    }
    assert_true(img_rejected is Err(@client.UnsupportedProvider))
    let unknown_cap = @client.Client(
      auth=OpenAIOAuth(store_path~, config~, supports_images=None),
      model=Custom("uncached-model", context_window=128_000),
      api_url="\{base_url}/backend-api/codex/responses",
      thinking=No,
      retry_attempts=1,
    )
    assert_false(unknown_cap.supports_image_input())
    let unknown_resp = unknown_cap.chat([
      ChatMessage(User, content=[ImageUrl(url="data:image/png;base64,AA==")]),
      ChatMessage(User, content=[Text("follow-up")]),
    ])
    assert_eq(unknown_resp.content, "ok")
    let basic_resp = basic.chat([ChatMessage(User, content=[Text("plain")])])
    assert_eq(basic_resp.content, "ok")
    assert_false(
      seen_bodies[seen_bodies.length() - 1].contains("\"reasoning\""),
    )
  })
}

///|
async test "openai oauth sends explicit reasoning_effort, falls back to default, and maps Max to max" {
  guard bind_test_server(
      "local TCP bind unavailable; skipping responses reasoning_effort test",
    )
    is Some(server) else {
    return
  }
  let tmp_dir = @fs.tmpdir(prefix="openseek-responses-effort-")
  defer (@fs.rmdir(tmp_dir, recursive=true) catch { _ => () })
  let store_path = @path.Path(tmp_dir).join("openai-oauth.json").to_string()
  let jwt = make_oauth_test_jwt("acct-effort-1", plan="pro")
  @openai_oauth.save_credentials(path=store_path, {
    access_token: jwt,
    refresh_token: "rt-effort",
    expires_at_ms: @env.now().reinterpret_as_int64() + 3_600_000L,
    account_id: "acct-effort-1",
    email: Some("dev@example.com"),
    plan_type: Some("pro"),
  })
  let cache_json : Json = {
    "version": 1,
    "models": [
      {
        "slug": "gpt-6.2-sol",
        "display_name": "GPT-6.2-Sol",
        "default_reasoning_level": "low",
        "supported_reasoning_levels": [
          "low", "medium", "high", "xhigh", "max", "ultra",
        ],
        "supports_images": true,
      },
    ],
  }
  @fs.write_file(
    store_path + ".models.json",
    cache_json.stringify(),
    create_mode=CreateOrTruncate,
  )
  let seen_efforts : Array[String] = []
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      server.run_forever((req, body, conn) => {
        ignore(req)
        let text = body.read_all().text()
        let parsed = @json.parse(text) catch { _ => Json::null() }
        let effort = match parsed {
          { "reasoning": { "effort": String(e), .. }, .. } => e
          _ => ""
        }
        seen_efforts.push(effort)
        conn.send_response(200, "OK", extra_headers={
          "Content-Type": "text/event-stream",
        })
        let completed : Json = {
          "type": "response.completed",
          "response": {
            "status": "completed",
            "output": [
              {
                "type": "message",
                "content": [{ "type": "output_text", "text": "ok" }],
              },
            ],
            "usage": {
              "input_tokens": 1,
              "output_tokens": 1,
              "total_tokens": 2,
            },
          },
        }
        conn.write("data: \{completed.stringify()}\n\n")
        conn.end_response()
      })
    })
    let base_url = "http://127.0.0.1:\{server.addr.port()}"
    let config : @openai_oauth.Config = {
      ..@openai_oauth.Config::default(),
      token_url: "\{base_url}/oauth/token",
      models_url: "\{base_url}/backend-api/codex/models",
    }
    let model = @deepseek.Model::Custom("gpt-6.2-sol", context_window=500_000)
    let auth = @client.AuthSource::OpenAIOAuth(
      store_path~,
      config~,
      supports_images=Some(true),
    )
    let low_client = @client.Client(
      auth~,
      model~,
      api_url="\{base_url}/backend-api/codex/responses",
      thinking=High,
      reasoning_effort="low",
      retry_attempts=1,
    )
    ignore(low_client.chat([ChatMessage(User, content=[Text("a")])]))
    let ultra_client = @client.Client(
      auth~,
      model~,
      api_url="\{base_url}/backend-api/codex/responses",
      thinking=High,
      reasoning_effort="ultra",
      retry_attempts=1,
    )
    ignore(ultra_client.chat([ChatMessage(User, content=[Text("b")])]))
    let fallback_client = @client.Client(
      auth~,
      model~,
      api_url="\{base_url}/backend-api/codex/responses",
      thinking=High,
      reasoning_effort="bogus",
      retry_attempts=1,
    )
    ignore(fallback_client.chat([ChatMessage(User, content=[Text("c")])]))
    let max_client = @client.Client(
      auth~,
      model~,
      api_url="\{base_url}/backend-api/codex/responses",
      thinking=Max,
      retry_attempts=1,
    )
    ignore(max_client.chat([ChatMessage(User, content=[Text("d")])]))
    assert_eq(seen_efforts, ["low", "ultra", "low", "max"])
  })
}
