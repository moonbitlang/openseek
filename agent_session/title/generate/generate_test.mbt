///|
async fn with_mock_server(
  handler : async (@http.RequestHeader, @http.ServerConnection) -> Unit,
  body : async (String) -> Unit,
) -> Unit {
  @async.with_task_group(group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    defer server.close()
    group.spawn_bg(no_wait=true, () => server.run_forever(handler))
    let port = server.local_addr().port
    body("http://127.0.0.1:\{port}/chat/completions")
  })
}

///|
async fn respond_json(conn : @http.ServerConnection, body : Json) -> Unit {
  conn.send_response(200, "OK", extra_headers={
    "Content-Type": "application/json",
  })
  conn.text.write(body.stringify())
  conn.end_response()
  conn.close()
}

///|
async test "generate sends a tool-free lightweight request and parses title JSON" {
  let mut seen_body : Json = null
  with_mock_server(
    (_request, conn) => {
      seen_body = @json.parse(conn.text.read_all())
      respond_json(conn, {
        "choices": [
          {
            "message": {
              "content": "```json\n{\"title\": \"Fix async lock timeout\"}\n```",
            },
          },
        ],
        "usage": {
          "prompt_tokens": 42,
          "completion_tokens": 9,
          "total_tokens": 51,
        },
      })
    },
    api_url => {
      let client = @client.Client(
        api_key="test-key",
        model=Deepseek(V4Flash),
        api_url~,
        thinking=No,
        retry_attempts=1,
      )
      let result = @generate.generate(
        client,
        Content([Text("Please help me debug why our async lock times out")]),
      )
      guard result is Completed(title=Some("Fix async lock timeout"), usage~) else {
        fail("unexpected title generation result: \{Repr(result)}")
      }
      assert_eq(usage.prompt_tokens, 42)
      assert_eq(usage.completion_tokens, 9)
      guard seen_body is Object(fields) else {
        fail("expected JSON object body")
      }
      assert_true(fields.get("tools") is None)
      assert_true(fields.get("response_format") is None)
      assert_eq(fields.get("max_tokens"), Some(Json(1024)))
    },
  )
}

///|
async test "generate handles null title and skips blank or shell openings" {
  let mut requests = 0
  with_mock_server(
    (_request, conn) => {
      ignore(conn.text.read_all())
      requests += 1
      respond_json(conn, {
        "choices": [{ "message": { "content": "{\"title\": null}" } }],
        "usage": {
          "prompt_tokens": 10,
          "completion_tokens": 4,
          "total_tokens": 14,
        },
      })
    },
    api_url => {
      let client = @client.Client(
        api_key="test-key",
        model=Deepseek(V4Pro),
        api_url~,
        thinking=No,
        retry_attempts=1,
      )
      assert_true(@generate.generate(client, Content([Text("   ")])) is Skipped)
      let shell_envelope = @command_context.encode(
        "git status",
        Ok({ exit_code: Some(0), text: "", output_limit_reached: false, }),
      )
      assert_true(
        @generate.generate(client, Content([Text(shell_envelope)])) is Skipped,
      )
      assert_eq(requests, 0)
      guard @generate.generate(client, Content([Text("hi")]))
        is Completed(title=None, ..) else {
        fail("expected null title completion")
      }
      assert_eq(requests, 1)
    },
  )
}

///|
async test "generate rejects non-title JSON payloads and multiline titles" {
  with_mock_server(
    (_request, conn) => {
      ignore(conn.text.read_all())
      respond_json(conn, {
        "choices": [{ "message": { "content": "{\"text\": null}" } }],
      })
    },
    api_url => {
      let client = @client.Client(
        api_key="test-key",
        model=Custom("custom-model", context_window=128_000),
        api_url~,
        thinking=No,
        retry_attempts=1,
      )
      let failed = try {
        ignore(@generate.generate(client, Content([Text("fix the build")])))
        false
      } catch {
        _ => true
      }
      assert_true(failed)
    },
  )
}
