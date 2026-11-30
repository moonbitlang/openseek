///|
test "checkout replies retain the desktop status tags and optional details" {
  let cases : Array[(@types.GithubCheckoutReply, Json)] = [
    (CheckoutSuccess("topic"), { "status": "success", "branch": "topic" }),
    (CheckoutNeedsConfirmation, { "status": "uncommitted_changes" }),
    (
      CheckoutFailure("failed", None),
      { "status": "error", "message": "failed" },
    ),
    (
      CheckoutFailure("failed", Some("details")),
      { "status": "error", "message": "failed", "details": "details" },
    ),
  ]
  for (value, wire) in cases {
    assert_true(value.to_json() == wire)
    assert_true((@json.from_json(wire) : @types.GithubCheckoutReply) == value)
  }
}

///|
test "older branch messages accept missing or null diffstat and ignore unknown fields" {
  for
    wire in (
      [
        { "branch": "main" },
        { "branch": "main", "diffstat": null, "future": 1 },
      ] : Array[Json]) {
    let reply : @types.GitBranchReply = @json.from_json(wire)
    assert_eq(reply.branch, Some("main"))
    assert_eq(reply.diffstat, None)
    assert_true(reply.to_json() == { "branch": "main" })
  }
}
