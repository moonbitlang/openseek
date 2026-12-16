///|
test "DeepSeek balance reports every currency and availability" {
  let balance = parse_deepseek_balance({
    "is_available": true,
    "balance_infos": [
      {
        "currency": "CNY",
        "total_balance": "110.00",
        "granted_balance": "10.00",
        "topped_up_balance": "100.00",
      },
    ],
  })
  assert_eq(balance, {
    available: true,
    amounts: [{ currency: "CNY", amount: 110.0, }],
  })
}

///|
test "DeepSeek reports an exhausted account as unavailable" {
  let balance = parse_deepseek_balance({
    "is_available": false,
    "balance_infos": [{ "currency": "USD", "total_balance": "0.00" }],
  })
  assert_eq(balance, {
    available: false,
    amounts: [{ currency: "USD", amount: 0.0, }],
  })
}

///|
test "malformed DeepSeek balance fails instead of reading as zero" {
  let result = Ok(
    parse_deepseek_balance({
      "is_available": true,
      "balance_infos": [{ "currency": "CNY", "total_balance": "n/a" }],
    }),
  ) catch {
    error => Err(error)
  }
  assert_true(result is Err(MalformedBalance))
}

///|
test "OpenRouter reports remaining cap or None when uncapped" {
  let capped = parse_openrouter_balance({
    "data": {
      "label": "k",
      "limit": 10.0,
      "usage": 7.5,
      "limit_remaining": 2.5,
    },
  })
  assert_eq(
    capped,
    Some({ available: true, amounts: [{ currency: "USD", amount: 2.5, }], }),
  )
  let uncapped = parse_openrouter_balance({
    "data": {
      "label": "k",
      "limit": null,
      "usage": 7.5,
      "limit_remaining": null,
    },
  })
  assert_eq(uncapped, None)
}

///|
test "MoonBit 365 quota reports configured limits, uncapped usage, disabled accounts, and proxy config errors" {
  let capped = parse_moonbit365_quota({
    "enabled": true,
    "configured": true,
    "five_hour_used_cny": "1.25",
    "five_hour_limit_cny": 20,
    "weekly_used_cny": "12.5",
    "weekly_limit_cny": null,
    "monthly_used_cny": "45.2",
    "monthly_limit_cny": 300,
    "total_used_cny": "120.5",
    "total_limit_cny": null,
  })
  assert_eq(
    capped,
    QuotaReported({
      enabled: true,
      credits: None,
      windows: [
        { period: FiveHour, used: 1.25, limit: Some(20.0), },
        { period: Monthly, used: 45.2, limit: Some(300.0), },
      ],
    }),
  )
  let uncapped = parse_moonbit365_quota({
    "enabled": true,
    "configured": true,
    "five_hour_used_cny": "0",
    "five_hour_limit_cny": null,
    "weekly_used_cny": "2.5",
    "weekly_limit_cny": null,
    "monthly_used_cny": "18.75",
    "monthly_limit_cny": null,
    "total_used_cny": "40",
    "total_limit_cny": null,
  })
  assert_eq(
    uncapped,
    QuotaReported({
      enabled: true,
      credits: None,
      windows: [{ period: Monthly, used: 18.75, limit: None, }],
    }),
  )
  let disabled = parse_moonbit365_quota({
    "enabled": false,
    "configured": false,
    "five_hour_used_cny": "0",
    "five_hour_limit_cny": null,
    "weekly_used_cny": "0",
    "weekly_limit_cny": null,
    "monthly_used_cny": "0",
    "monthly_limit_cny": null,
    "total_used_cny": "0",
    "total_limit_cny": null,
  })
  assert_eq(
    disabled,
    QuotaReported({ enabled: false, credits: None, windows: [], }),
  )
  let unconfigured = parse_moonbit365_quota({
    "enabled": true,
    "configured": false,
  })
  assert_eq(unconfigured, BalanceFailed("MoonBit 365 proxy is not configured"))
  let unreadable = parse_moonbit365_quota({
    "enabled": true,
    "configured": false,
    "config_error": "key_unreadable",
  })
  assert_eq(unreadable, BalanceFailed("MoonBit 365 proxy is unavailable"))
}

///|
test "MoonBit 365 quota parses credit balance, expiry, and pre-cutover mode" {
  // Credit grants enabled with no spending caps: keep the uncapped Monthly window
  // on the wire for revision-19 frontends that ignore `credits`.
  let credits_only = parse_moonbit365_quota({
    "enabled": true,
    "configured": true,
    "credits_enabled": true,
    "available_credits_cny": "70.5",
    "next_expires_at": "2026-12-15T16:00:00.000000Z",
    "five_hour_used_cny": "0",
    "five_hour_limit_cny": null,
    "weekly_used_cny": "0",
    "weekly_limit_cny": null,
    "monthly_used_cny": "29.5",
    "monthly_limit_cny": null,
    "total_used_cny": "29.5",
    "total_limit_cny": null,
  })
  assert_eq(
    credits_only,
    QuotaReported({
      enabled: true,
      credits: Some({
        available_cny: 70.5,
        next_expires_at: Some("2026-12-15T16:00:00.000000Z"),
      }),
      windows: [{ period: Monthly, used: 29.5, limit: None, }],
    }),
  )
  // Credit grants enabled alongside a weekly cap and permanent (null) expiry.
  let credits_and_cap = parse_moonbit365_quota({
    "enabled": true,
    "configured": true,
    "credits_enabled": true,
    "available_credits_cny": "100",
    "next_expires_at": null,
    "five_hour_used_cny": "0",
    "five_hour_limit_cny": null,
    "weekly_used_cny": "5",
    "weekly_limit_cny": 20,
    "monthly_used_cny": "5",
    "monthly_limit_cny": null,
    "total_used_cny": "5",
    "total_limit_cny": null,
  })
  assert_eq(
    credits_and_cap,
    QuotaReported({
      enabled: true,
      credits: Some({ available_cny: 100.0, next_expires_at: None, }),
      windows: [{ period: Weekly, used: 5.0, limit: Some(20.0), }],
    }),
  )
  // Pre-cutover (`credits_enabled: false`) ignores credit fields and keeps legacy mode.
  let pre_cutover = parse_moonbit365_quota({
    "enabled": true,
    "configured": true,
    "credits_enabled": false,
    "available_credits_cny": "100",
    "next_expires_at": "2026-12-15T16:00:00.000000Z",
    "five_hour_used_cny": "0",
    "five_hour_limit_cny": null,
    "weekly_used_cny": "0",
    "weekly_limit_cny": null,
    "monthly_used_cny": "12",
    "monthly_limit_cny": null,
    "total_used_cny": "12",
    "total_limit_cny": null,
  })
  assert_eq(
    pre_cutover,
    QuotaReported({
      enabled: true,
      credits: None,
      windows: [{ period: Monthly, used: 12.0, limit: None, }],
    }),
  )
  // Malformed credit payloads fail cleanly rather than reading as zero.
  for
    bad in (
      [
        {
          "enabled": true,
          "configured": true,
          "credits_enabled": "yes",
          "five_hour_used_cny": "0",
          "weekly_used_cny": "0",
          "monthly_used_cny": "0",
          "total_used_cny": "0",
        },
        {
          "enabled": true,
          "configured": true,
          "credits_enabled": true,
          "five_hour_used_cny": "0",
          "weekly_used_cny": "0",
          "monthly_used_cny": "0",
          "total_used_cny": "0",
        },
        {
          "enabled": true,
          "configured": true,
          "credits_enabled": true,
          "available_credits_cny": "-1",
          "five_hour_used_cny": "0",
          "weekly_used_cny": "0",
          "monthly_used_cny": "0",
          "total_used_cny": "0",
        },
        {
          "enabled": true,
          "configured": true,
          "credits_enabled": true,
          "available_credits_cny": "10",
          "next_expires_at": 12345,
          "five_hour_used_cny": "0",
          "weekly_used_cny": "0",
          "monthly_used_cny": "0",
          "total_used_cny": "0",
        },
        {
          "enabled": true,
          "configured": true,
          "credits_enabled": true,
          "available_credits_cny": "10",
          "next_expires_at": "   ",
          "five_hour_used_cny": "0",
          "weekly_used_cny": "0",
          "monthly_used_cny": "0",
          "total_used_cny": "0",
        },
      ] : Array[Json]) {
    let result = Ok(parse_moonbit365_quota(bad)) catch { error => Err(error) }
    assert_true(result is Err(MalformedBalance))
  }
}
