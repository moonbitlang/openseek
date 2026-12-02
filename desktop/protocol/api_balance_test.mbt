///|
test "balance and quota replies survive the wire in every state" {
  let replies : Array[@protocol.ApiBalanceReply] = [
    BalanceReported({
      available: true,
      amounts: [{ currency: "CNY", amount: 110.5, }],
    }),
    QuotaReported({
      enabled: true,
      credits: None,
      windows: [
        { period: FiveHour, used: 1.25, limit: Some(20.0), },
        { period: Weekly, used: 12.5, limit: Some(100.0), },
        { period: Monthly, used: 45.2, limit: None, },
        { period: Total, used: 120.0, limit: Some(500.0), },
      ],
    }),
    QuotaReported({
      enabled: true,
      credits: Some({
        available_cny: 70.0,
        next_expires_at: Some("2026-12-15T16:00:00.000000Z"),
      }),
      windows: [{ period: Weekly, used: 12.5, limit: Some(20.0), }],
    }),
    QuotaReported({
      enabled: true,
      credits: Some({ available_cny: 50.0, next_expires_at: None, }),
      windows: [],
    }),
    QuotaReported({ enabled: false, credits: None, windows: [], }),
    BalanceUnsupported,
    BalanceFailed("DeepSeek answered HTTP 401"),
  ]
  for reply in replies {
    let decoded : @protocol.ApiBalanceReply = @json.from_json(reply.to_json())
    assert_eq(decoded, reply)
  }
  // Legacy hosts omit `credits`; decoders treat absence as credits disabled.
  let legacy : @protocol.ApiBalanceReply = @json.from_json({
    "status": "quota",
    "enabled": true,
    "windows": [{ "period": "monthly", "used": 10.0 }],
  })
  assert_eq(
    legacy,
    QuotaReported({
      enabled: true,
      credits: None,
      windows: [{ period: Monthly, used: 10.0, limit: None, }],
    }),
  )
}
