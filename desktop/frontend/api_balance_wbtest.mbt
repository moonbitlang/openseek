///|
fn balance_moonbit365_settings(
  signed_in~ : Bool,
  revision~ : Int32 = 1,
) -> HostSettings {
  HostSettings::from_status({
    revision,
    provider: "moonbit365",
    providers: {
      "moonbit365": {
        api_url: if signed_in {
          Some("https://moonbit365.com/v1/deepseek/chat/completions")
        } else {
          None
        },
        has_api_key: signed_in,
      },
    },
    followup_behavior: "steer",
    prompt_source: "builtin_moonbit_guide",
    custom_prompt: "",
    models: [],
  })
}

///|
test "balances read as money in the provider's currency" {
  assert_eq(
    format_balance_amount({ currency: "CNY", amount: 110.0, }),
    "¥110.00",
  )
  assert_eq(format_balance_amount({ currency: "USD", amount: 0.054, }), "$0.05")
  assert_eq(
    format_balance_amount({ currency: "EUR", amount: 3.1, }),
    "3.10 EUR",
  )
}

///|
test "the composer warns only when a BYOK balance is exhausted or nearly so" {
  assert_true(
    balance_warning(
      { available: false, amounts: [{ currency: "CNY", amount: 50.0, }], },
      "DeepSeek",
    )
    is Some(ExhaustedBalanceNotice("DeepSeek")),
  )
  assert_true(
    balance_warning(
      { available: true, amounts: [{ currency: "CNY", amount: 1.5, }], },
      "DeepSeek",
    )
    is Some(LowBalanceNotice("DeepSeek", "¥1.50")),
  )
  assert_true(
    balance_warning(
      {
        available: true,
        amounts: [
          { currency: "CNY", amount: 1.5, },
          { currency: "USD", amount: 5.0, },
        ],
      },
      "DeepSeek",
    )
    is None,
  )
}

///|
test "MoonBit 365 quota formatting and warnings cover disabled, capped, uncapped, low, and exhausted states" {
  assert_eq(
    format_quota(English, { enabled: false, credits: None, windows: [], }),
    ("Proxy access is not enabled for this account", true),
  )
  assert_true(
    quota_warning(English, { enabled: false, credits: None, windows: [], })
    is Some(QuotaDisabledNotice),
  )
  assert_eq(
    format_quota(SimplifiedChinese, {
      enabled: true,
      credits: None,
      windows: [
        { period: FiveHour, used: 1.25, limit: Some(20.0), },
        { period: Monthly, used: 45.2, limit: Some(300.0), },
      ],
    }),
    ("5小时 ¥1.25 / ¥20.00 · 本月 ¥45.20 / ¥300.00", false),
  )
  assert_eq(
    format_quota(English, {
      enabled: true,
      credits: None,
      windows: [{ period: Monthly, used: 18.75, limit: None, }],
    }),
    ("Month ¥18.75 (no limit)", false),
  )
  // Longest-lived exhausted cap wins (Monthly over FiveHour).
  assert_true(
    quota_warning(English, {
      enabled: true,
      credits: None,
      windows: [
        { period: FiveHour, used: 20.0, limit: Some(20.0), },
        { period: Monthly, used: 300.0, limit: Some(300.0), },
      ],
    })
    is Some(ExhaustedQuotaNotice("Month")),
  )
  // Low warning picks the tightest remaining cap under ¥2.00.
  assert_true(
    quota_warning(English, {
      enabled: true,
      credits: None,
      windows: [
        { period: FiveHour, used: 18.8, limit: Some(20.0), },
        { period: Weekly, used: 99.5, limit: Some(100.0), },
      ],
    })
    is Some(LowQuotaNotice("Week", "¥0.50")),
  )
  assert_true(
    quota_warning(English, {
      enabled: true,
      credits: None,
      windows: [{ period: Monthly, used: 10.0, limit: Some(100.0), }],
    })
    is None,
  )
}

///|
test "MoonBit 365 credit balance formatting and warnings follow server admission priority" {
  let expiry = "2026-12-15T16:00:00.000000Z"
  // Independently verify 6-digit fractional RFC3339 localization in a fixed zone.
  let utc_formatted = format_expiry_timestamp_in_zone(expiry, "en-US", "UTC")
  assert_true(utc_formatted.has_prefix("Dec 15, 2026"))
  assert_true(utc_formatted.contains("4:00"))
  assert_true(utc_formatted.contains("PM"))
  // Uncapped Monthly fallback window on the wire is hidden when credits are shown.
  let (credit_summary, credit_warn) = format_quota(English, {
    enabled: true,
    credits: Some({ available_cny: 70.0, next_expires_at: Some(expiry), }),
    windows: [{ period: Monthly, used: 29.5, limit: None, }],
  })
  assert_false(credit_warn)
  assert_true(credit_summary.has_prefix("Available ¥70.00 (next expiry "))
  assert_true(credit_summary.has_suffix(")"))
  assert_false(credit_summary.contains(expiry))
  assert_false(credit_summary.contains("Month"))
  assert_eq(
    format_quota(SimplifiedChinese, {
      enabled: true,
      credits: Some({ available_cny: 100.0, next_expires_at: None, }),
      windows: [{ period: Weekly, used: 5.0, limit: Some(20.0), }],
    }),
    ("可用额度 ¥100.00 · 本周 ¥5.00 / ¥20.00", false),
  )
  // Zero available credits marks the status as exhausted even with no spending cap hit.
  assert_eq(
    format_quota(English, {
      enabled: true,
      credits: Some({ available_cny: 0.0, next_expires_at: None, }),
      windows: [{ period: Weekly, used: 0.0, limit: Some(20.0), }],
    }),
    (
      "Available ¥0.00 · Week ¥0.00 / ¥20.00 — not enough for new requests",
      true,
    ),
  )
  // Credit exhaustion takes precedence over spending-cap exhaustion.
  assert_true(
    quota_warning(English, {
      enabled: true,
      credits: Some({ available_cny: 0.0, next_expires_at: None, }),
      windows: [{ period: Total, used: 100.0, limit: Some(100.0), }],
    })
    is Some(ExhaustedCreditsNotice),
  )
  // Low warning compares available credits against tightest spending cap.
  assert_true(
    quota_warning(English, {
      enabled: true,
      credits: Some({ available_cny: 1.2, next_expires_at: None, }),
      windows: [{ period: Weekly, used: 18.5, limit: Some(20.0), }],
    })
    is Some(LowCreditsNotice("¥1.20")),
  )
  assert_true(
    quota_warning(English, {
      enabled: true,
      credits: Some({ available_cny: 1.5, next_expires_at: None, }),
      windows: [{ period: Weekly, used: 19.5, limit: Some(20.0), }],
    })
    is Some(LowQuotaNotice("Week", "¥0.50")),
  )
  // Equal sub-cent headroom (¥0.004 credits vs ¥10 - ¥9.996 weekly cap) prefers
  // credits at fixed-point precision and avoids rounding either notice to ¥0.00.
  assert_true(
    quota_warning(English, {
      enabled: true,
      credits: Some({ available_cny: 0.004, next_expires_at: None, }),
      windows: [{ period: Weekly, used: 9.996, limit: Some(10.0), }],
    })
    is Some(LowCreditsNotice("<¥0.01")),
  )
  assert_true(
    quota_warning(English, {
      enabled: true,
      credits: Some({ available_cny: 0.01, next_expires_at: None, }),
      windows: [{ period: Weekly, used: 9.996, limit: Some(10.0), }],
    })
    is Some(LowQuotaNotice("Week", "<¥0.01")),
  )
  // Positive sub-cent credits stay distinct from an exhausted zero balance.
  assert_eq(
    format_quota(English, {
      enabled: true,
      credits: Some({ available_cny: 0.004, next_expires_at: None, }),
      windows: [],
    }),
    ("Available <¥0.01", false),
  )
  assert_true(
    quota_warning(English, {
      enabled: true,
      credits: Some({ available_cny: 0.004, next_expires_at: None, }),
      windows: [],
    })
    is Some(LowCreditsNotice("<¥0.01")),
  )
  // Healthy credit balance with no low cap emits no warning.
  assert_true(
    quota_warning(English, {
      enabled: true,
      credits: Some({ available_cny: 50.0, next_expires_at: Some(expiry), }),
      windows: [],
    })
    is None,
  )
}

///|
test "one settings save asks for the balance once and drops superseded replies" {
  let settings = host_settings(provider="deepseek", has_deepseek_key=true)
  let base = test_model().map_host_settings(Local, _ => {
    HostSettingsMirror::loading()
  })
  let (_, loaded) = update_dev(
    test_dispatch(),
    HostSettingsLoaded(
      settings,
      connection_generation=Some(base.focused_connection_generation()),
    ),
    base,
  )
  assert_true(loaded.api_balance.loading())
  let first = loaded.api_balance.request
  // The broadcast echo of the same revision does not ask again.
  let (_, echoed) = update_dev(
    test_dispatch(),
    HostSettingsLoaded(settings, connection_generation=None),
    loaded,
  )
  assert_eq(echoed.api_balance.request, first)
  let (_, refreshed) = update(test_dispatch(), RefreshApiBalance, echoed)
  let stale : @protocol.ApiBalanceReply = BalanceReported({
    available: true,
    amounts: [{ currency: "CNY", amount: 9.0, }],
  })
  let (_, ignored) = update_dev(
    test_dispatch(),
    ApiBalanceLoaded(stale, request=first),
    refreshed,
  )
  assert_true(
    ignored.api_balance.reply() is None && ignored.api_balance.loading(),
  )
  let (_, applied) = update_dev(
    test_dispatch(),
    ApiBalanceLoaded(
      BalanceReported({
        available: false,
        amounts: [{ currency: "CNY", amount: 0.0, }],
      }),
      request=refreshed.api_balance.request,
    ),
    ignored,
  )
  assert_false(applied.api_balance.loading())
  assert_true(applied.balance_notice() is Some(BalanceNotice(..)))
}

///|
test "MoonBit 365 settings settle triggers quota query only when signed in and warns on exhaustion" {
  let base = test_model().map_host_settings(Local, _ => {
    HostSettingsMirror::loading()
  })
  let (_, signed_out) = update_dev(
    test_dispatch(),
    HostSettingsLoaded(
      balance_moonbit365_settings(signed_in=false, revision=1),
      connection_generation=Some(base.focused_connection_generation()),
    ),
    base,
  )
  assert_false(signed_out.api_balance.loading())
  assert_true(signed_out.api_balance.reply() is None)
  let (_, signed_in) = update_dev(
    test_dispatch(),
    HostSettingsLoaded(
      balance_moonbit365_settings(signed_in=true, revision=2),
      connection_generation=None,
    ),
    signed_out,
  )
  assert_true(signed_in.api_balance.loading())
  let (_, exhausted) = update_dev(
    test_dispatch(),
    ApiBalanceLoaded(
      QuotaReported({
        enabled: true,
        credits: None,
        windows: [{ period: FiveHour, used: 20.0, limit: Some(20.0), }],
      }),
      request=signed_in.api_balance.request,
    ),
    signed_in,
  )
  assert_false(exhausted.api_balance.loading())
  assert_true(exhausted.balance_notice() is Some(BalanceNotice(..)))
  // Zero credit balance also surfaces a composer notice when no spending cap is set.
  let (_, credits_exhausted) = update_dev(
    test_dispatch(),
    ApiBalanceLoaded(
      QuotaReported({
        enabled: true,
        credits: Some({ available_cny: 0.0, next_expires_at: None, }),
        windows: [],
      }),
      request=signed_in.api_balance.request,
    ),
    signed_in,
  )
  assert_true(credits_exhausted.balance_notice() is Some(BalanceNotice(..)))
}

///|
test "providers without a balance query never ask" {
  let base = test_model().map_host_settings(Local, _ => {
    HostSettingsMirror::loading()
  })
  let (_, loaded) = update_dev(
    test_dispatch(),
    HostSettingsLoaded(
      host_settings(provider="glm", has_glm_key=true),
      connection_generation=Some(base.focused_connection_generation()),
    ),
    base,
  )
  assert_false(loaded.api_balance.loading())
  assert_true(loaded.api_balance.reply() is None)
}

///|
test "a reply in flight when the host was left never lands after returning" {
  let (_, pending) = update(test_dispatch(), RefreshApiBalance, test_model())
  let sent = pending.api_balance.request
  let returned = pending.reset_api_setup()
  let (_, late) = update_dev(
    test_dispatch(),
    ApiBalanceLoaded(
      BalanceReported({
        available: false,
        amounts: [{ currency: "CNY", amount: 0.0, }],
      }),
      request=sent,
    ),
    returned,
  )
  assert_true(late.api_balance.reply() is None)
  assert_true(late.balance_notice() is None)
}
