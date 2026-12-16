///|
async test "api_balance queries /v1/deepseek/status with the signed-in MoonBit 365 account bearer token" {
  let session : Ref[@engine.ProxyAccount?] = Ref(None)
  with_test_settings(account_session=() => session.val, manager => {
    let seen_path : Ref[String] = Ref("")
    let seen_auth : Ref[String] = Ref("")
    @async.with_task_group(group => {
      let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
      defer server.close()
      group.spawn_bg(no_wait=true, () => {
        server.run_forever((request, conn) => {
          seen_path.val = request.path
          seen_auth.val = request.headers.get("authorization").unwrap_or("")
          conn.skip_request_body()
          conn.send_response(200, "OK", extra_headers={
            "Content-Type": "application/json",
          })
          conn.write(
            b"{\"enabled\":true,\"configured\":true,\"five_hour_used_cny\":\"2.5\",\"five_hour_limit_cny\":20,\"weekly_used_cny\":\"10\",\"weekly_limit_cny\":100,\"monthly_used_cny\":\"25\",\"monthly_limit_cny\":300,\"total_used_cny\":\"25\",\"total_limit_cny\":null}",
          )
          conn.end_response()
        })
      })
      let _ = @engine.update_settings(manager, {
        provider: Some("moonbit365"),
        providers: None,
      })
      // Signed out: unsupported without issuing a request.
      assert_eq(@engine.api_balance(manager), BalanceUnsupported)
      // Signing in advances the revision and enables the per-user quota query.
      session.val = Some({
        server_url: "http://127.0.0.1:\{server.local_addr().port}/",
        token: "ts_user_alice",
      })
      let after_signin = @engine.settings_status_changed(manager)
      assert_eq(after_signin.revision, 2)
      let reply = @engine.api_balance(manager)
      assert_eq(seen_path.val, "/v1/deepseek/status")
      assert_eq(seen_auth.val, "Bearer ts_user_alice")
      assert_eq(
        reply,
        QuotaReported({
          enabled: true,
          credits: None,
          windows: [
            { period: FiveHour, used: 2.5, limit: Some(20.0), },
            { period: Weekly, used: 10.0, limit: Some(100.0), },
            { period: Monthly, used: 25.0, limit: Some(300.0), },
          ],
        }),
      )
    })
  })
}
