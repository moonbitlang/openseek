///|
test "balance and quota replies survive the wire in every state" {
  let replies : Array[@protocol.ApiBalanceReply] = [
    BalanceReported({
      available: true,
      amounts: [{ currency: "CNY", amount: 110.5, }],
    }),
    QuotaReported({
      enabled: true,
      windows: [
        { period: FiveHour, used: 1.25, limit: Some(20.0), },
        { period: Weekly, used: 12.5, limit: Some(100.0), },
        { period: Monthly, used: 45.2, limit: None, },
        { period: Total, used: 120.0, limit: Some(500.0), },
      ],
    }),
    QuotaReported({ enabled: false, windows: [], }),
    BalanceUnsupported,
    BalanceFailed("DeepSeek answered HTTP 401"),
  ]
  for reply in replies {
    let decoded : @protocol.ApiBalanceReply = @json.from_json(reply.to_json())
    assert_eq(decoded, reply)
  }
}
