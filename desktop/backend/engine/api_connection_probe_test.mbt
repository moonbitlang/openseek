///|
async test "test_api_connection surfaces structured HTTP error messages from upstream" {
  with_test_settings(manager => {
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
      let settings = @engine.update_settings(manager, {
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
      let reply = @engine.test_api_connection(manager, {
        revision: settings.revision,
        model: None,
      })
      assert_eq(reply.error, Some("HTTP 403: Access denied for this account"))
    })
  })
}
