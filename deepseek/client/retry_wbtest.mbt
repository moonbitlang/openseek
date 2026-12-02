///|
test "retryable_http_error rejects every quota exhaustion marker independently" {
  let markers = [
    "insufficient_quota", "insufficient_credits", "five_hour_limit_reached", "weekly_limit_reached",
    "monthly_limit_reached", "total_limit_reached",
  ]
  for marker in markers {
    // Sole matching field in `type` (unrelated `code`).
    let by_type = "{\"error\":{\"type\":\"\{marker}\",\"code\":\"other\",\"message\":\"quota\"}}"
    assert_false(retryable_http_error(429, by_type))
    // Sole matching field in `code` (unrelated `type`), plus case/whitespace normalization.
    let by_code = "{\"error\":{\"type\":\"error\",\"code\":\"  \{marker.to_upper()}  \",\"message\":\"quota\"}}"
    assert_false(retryable_http_error(429, by_code))
  }
}

///|
test "retryable_http_error keeps rate-limit 429 and 5xx retryable and rejects other 4xx" {
  for
    body in [
      "{\"error\":{\"type\":\"rate_limit_error\",\"code\":\"too_many_requests\",\"message\":\"slow down\"}}",
      "{\"error\":{\"type\":\"rate_limit_error\",\"code\":\"rate_limit_exceeded\"}}",
      "{\"error\":\"plain string error\"}", "plain text rate limit", "",
    ] {
    assert_true(retryable_http_error(429, body))
  }
  assert_true(
    retryable_http_error(500, "{\"error\":{\"type\":\"insufficient_quota\"}}"),
  )
  assert_true(retryable_http_error(502, "bad gateway"))
  assert_true(retryable_http_error(503, "service unavailable"))
  assert_false(retryable_http_error(400, "bad request"))
  assert_false(retryable_http_error(401, "unauthorized"))
  assert_false(retryable_http_error(403, "forbidden"))
}
