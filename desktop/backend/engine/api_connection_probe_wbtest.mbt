///|
async fn resolve_api_connection_probe(
  manager : EngineManager,
  payload : @protocol.ApiConnectionProbePayload,
) -> @client.Client {
  let target = read_api_connection_probe_target(manager, payload)
  build_api_connection_probe_client(target, payload)
}

///|
async test "test_api_connection surfaces structured HTTP error messages from upstream" {
  with_settings_dir((_dir, manager) => {
    @async.with_task_group(group => {
      let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
      defer server.close()
      group.spawn_bg(no_wait=true, () => {
        server.run_forever((_request, conn) => {
          conn.skip_request_body()
          conn.send_response(403, "Forbidden", extra_headers={
            "Content-Type": "application/json",
          })
          conn.write(
            b"{\"error\":{\"message\":\"Access denied for this account\",\"type\":\"permission_error\"}}",
          )
          conn.end_response()
        })
      })
      let _ = update_settings(manager, {
        provider: Some("custom"),
        providers: Some({
          "custom": {
            api_url: Some(
              "http://127.0.0.1:\{server.local_addr().port}/chat/completions",
            ),
            api_key: Some("sk-test"),
          },
        }),
      })
      let reply = test_api_connection(manager, {
        revision: manager.settings_revision,
        model: None,
      })
      assert_eq(reply.error, Some("HTTP 403: Access denied for this account"))
    })
  })
}

///|
async test "per-model connection probe resolves saved custom models and refuses unknown ids" {
  with_settings_dir((_dir, manager) => {
    let _ = update_settings(
      manager,
      {
        provider: Some("custom"),
        providers: Some({
          "custom": {
            api_url: Some("https://gateway.example/v1"),
            api_key: Some("sk-custom"),
          },
        }),
      },
      models=[
        {
          id: "gateway-chat",
          label: None,
          context_window: @protocol.DefaultCustomModelContextWindow,
        },
      ],
    )
    let payload : (String?) -> @protocol.ApiConnectionProbePayload = model => {
      revision: manager.settings_revision,
      model,
    }
    let probed = resolve_api_connection_probe(
      manager,
      payload(Some("gateway-chat")),
    )
    assert_eq(
      probed.model,
      Custom(
        "gateway-chat",
        context_window=@protocol.DefaultCustomModelContextWindow,
      ),
    )
    assert_eq(probed.api_url, "https://gateway.example/v1/chat/completions")
    let provider_default = resolve_api_connection_probe(manager, payload(None))
    assert_eq(
      provider_default.api_url,
      "https://gateway.example/v1/chat/completions",
    )
    let refusal = try {
      ignore(resolve_api_connection_probe(manager, payload(Some("gone"))))
      ""
    } catch {
      EngineError(message) => message
      _ => "unexpected error"
    }
    assert_eq(
      refusal, "Model gone is no longer saved. Add it again to test the connection.",
    )
  })
}

///|
test "format_http_probe_error formats OpenAI-style JSON errors and falls back for non-JSON" {
  assert_eq(
    format_http_probe_error(
      403, "{\"error\":{\"message\":\"DeepSeek proxy access is not enabled for this account\",\"type\":\"permission_error\",\"code\":\"access_denied\"}}",
    ),
    "HTTP 403: DeepSeek proxy access is not enabled for this account",
  )
  assert_eq(
    format_http_probe_error(503, "{\"error\":\"proxy_unavailable\"}"),
    "HTTP 503: proxy_unavailable",
  )
  assert_eq(
    format_http_probe_error(502, "<html>Bad Gateway</html>"),
    "HTTP 502: Could not read a streamed reply. Check the endpoint, API key, and model.",
  )
}
