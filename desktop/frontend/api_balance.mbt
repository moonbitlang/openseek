// The provider balance or MoonBit 365 proxy quota of the focused host's
// configured credential. Credentials never leave the host, so the host queries
// the provider (`settings.balance`) and the page mirrors the answer in
// Settings and warns in the composer when funds or quota are low or exhausted.

///|
/// Amounts below which a few more turns would exhaust a CNY or USD balance/quota.
const LowBalanceCny : Double = 2.0

///|
const LowBalanceUsd : Double = 0.3

///|
/// Grace margin past `next_expires_at` before re-querying so the server clock
/// has crossed the expiry boundary.
const BalanceExpiryGraceMs : Int64 = 1_000L

///|
/// Maximum single timer step (24h), well below JS `setTimeout`'s 32-bit limit.
const MaxExpiryTimerMs : Int64 = 86_400_000L

///|
#derive(Eq)
priv enum ApiBalanceLoad {
  Idle
  Loading(previous~ : @protocol.ApiBalanceReply?)
  Loaded(@protocol.ApiBalanceReply)
}

///|
#derive(Eq)
priv struct ApiBalanceState {
  load : ApiBalanceLoad
  // Monotonic request id. Replies to older requests are dropped, so a slow
  // answer for a replaced credential or previous host never overwrites current.
  request : Int32
  // The host settings revision the newest request was made for, so the
  // settings echo of one save (reply plus broadcast) asks only once.
  revision : Int32?
  // The last `next_expires_at` timestamp for which an automatic expiry refresh
  // already ran, preventing tight refresh loops under client/server clock skew.
  refreshed_expiry : String?
}

///|
fn ApiBalanceState::empty() -> ApiBalanceState {
  { load: Idle, request: 0, revision: None, refreshed_expiry: None, }
}

///|
fn ApiBalanceState::reply(self : ApiBalanceState) -> @protocol.ApiBalanceReply? {
  match self.load {
    Idle => None
    Loading(previous~) => previous
    Loaded(reply) => Some(reply)
  }
}

///|
fn ApiBalanceState::loading(self : ApiBalanceState) -> Bool {
  self.load is Loading(..)
}

///|
/// Drop what belongs to the previous host or connection. The request counter
/// moves past every request already sent so an in-flight reply can never match.
fn ApiBalanceState::forget(self : ApiBalanceState) -> ApiBalanceState {
  { ..ApiBalanceState::empty(), request: self.request + 1, }
}

///|
/// Whether `focused`'s settled settings name a provider with a balance or quota
/// query and the bridge is connected.
fn api_balance_queryable_for(
  focused : @interop.ChannelId,
  bridge : BridgeState,
  settings : HostSettings?,
) -> Bool {
  !@interop.is_native_ssh(focused) &&
  bridge is Connected &&
  settings is Some(settings) &&
  settings.endpoint.provider is (Deepseek | MoonBit365 | OpenRouter) &&
  settings.endpoint.ready()
}

///|
fn Model::api_balance_queryable(self : Model) -> Bool {
  self.focused_device() is Some(dev) &&
  api_balance_queryable_for(self.focused, dev.bridge, dev.host_settings.current)
}

///|
/// Ask the focused host for its provider balance or MoonBit 365 quota.
/// `force` re-asks for an already-queried revision (manual Refresh or after a
/// finished run that just spent from the balance/quota).
fn Model::refresh_api_balance(
  self : Model,
  dispatch : @cmd.Emit[Msg],
  force~ : Bool,
  refreshed_expiry? : String,
) -> (@cmd.Cmd, Model) {
  guard self.api_balance_queryable() else {
    return (@cmd.none, { ..self, api_balance: self.api_balance.forget(), })
  }
  let revision = self.host_settings().map(settings => settings.revision)
  if !force && self.api_balance.revision == revision {
    return (@cmd.none, self)
  }
  let request = self.api_balance.request + 1
  // Keep the previous reply visible only when refreshing the same revision;
  // a new revision may belong to a different provider or account.
  let previous = if self.api_balance.revision == revision {
    self.api_balance.reply()
  } else {
    None
  }
  (
    fetch_api_balance(dispatch, self.focused, request),
    {
      ..self,
      api_balance: {
        load: Loading(previous~),
        request,
        revision,
        refreshed_expiry,
      },
    },
  )
}

///|
extern "js" fn balance_now_ms() -> Double =
  #| () => Date.now()

///|
extern "js" fn parse_iso_timestamp_ms(value : String) -> Double =
  #| value => Date.parse(value)

///|
/// Milliseconds to wait before checking whether `expires_at` has elapsed.
/// Long horizons step in 24-hour chunks so `setTimeout` never overflows 32 bits.
fn balance_expiry_delay_ms(expires_at : String, now_ms : Int64) -> Int32? {
  let parsed = parse_iso_timestamp_ms(expires_at)
  if parsed.is_nan() || parsed.is_inf() {
    return None
  }
  let remaining = parsed.to_int64() - now_ms + BalanceExpiryGraceMs
  let clamped = if remaining <= BalanceExpiryGraceMs {
    BalanceExpiryGraceMs
  } else if remaining > MaxExpiryTimerMs {
    MaxExpiryTimerMs
  } else {
    remaining
  }
  Some(clamped.to_int())
}

///|
fn schedule_balance_expiry(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  request : Int32,
  expires_at : String,
  now_ms : Int64,
) -> @cmd.Cmd {
  match balance_expiry_delay_ms(expires_at, now_ms) {
    Some(delay_ms) =>
      @cmd.delay(
        dispatch(FromDevice(channel, ApiBalanceExpired(request~, expires_at~))),
        delay_ms,
      )
    None => @cmd.none
  }
}

///|
fn fetch_api_balance(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  request : Int32,
) -> @cmd.Cmd {
  let dispatch = dispatch.map((msg : DeviceMsg) => FromDevice(channel, msg))
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply = @interop.bridge_request(
        channel,
        @commands.settings_balance,
        @protocol.EmptyPayload::NoPayload,
      ) catch {
        error => BalanceFailed(@interop.bridge_error_text(error))
      }
      scheduler.add(dispatch(ApiBalanceLoaded(reply, request~)))
    })
    |> ignore
  })
}

///|
/// Apply a reply when it answers the newest request for the focused host, and
/// arm a refresh timer when an active credit grant has a known next expiry.
fn Model::receive_api_balance_at(
  self : Model,
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  reply : @protocol.ApiBalanceReply,
  request : Int32,
  now_ms : Int64,
) -> (@cmd.Cmd, Model) {
  guard channel == self.focused && request == self.api_balance.request else {
    return (@cmd.none, self)
  }
  let next = {
    ..self,
    api_balance: { ..self.api_balance, load: Loaded(reply), },
  }
  let cmd = match reply {
    QuotaReported(
      {
        enabled: true,
        credits: Some({ available_cny, next_expires_at: Some(expires_at), }),
        ..
      },
    ) if available_cny > 0.0 &&
      self.api_balance.refreshed_expiry != Some(expires_at) =>
      schedule_balance_expiry(dispatch, channel, request, expires_at, now_ms)
    _ => @cmd.none
  }
  (cmd, next)
}

///|
fn Model::receive_api_balance(
  self : Model,
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  reply : @protocol.ApiBalanceReply,
  request : Int32,
) -> (@cmd.Cmd, Model) {
  self.receive_api_balance_at(
    dispatch,
    channel,
    reply,
    request,
    balance_now_ms().to_int64(),
  )
}

///|
/// Re-query the focused host once a grant's `next_expires_at` boundary passes.
/// Distant expiries re-arm another bounded timer until the timestamp is reached.
fn Model::handle_api_balance_expired_at(
  self : Model,
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  request : Int32,
  expires_at : String,
  now_ms : Int64,
) -> (@cmd.Cmd, Model) {
  guard channel == self.focused &&
    request == self.api_balance.request &&
    self.api_balance.refreshed_expiry != Some(expires_at) else {
    return (@cmd.none, self)
  }
  let parsed = parse_iso_timestamp_ms(expires_at)
  if parsed.is_nan() || parsed.is_inf() {
    return (@cmd.none, self)
  }
  if now_ms < parsed.to_int64() {
    return (
      schedule_balance_expiry(dispatch, channel, request, expires_at, now_ms),
      self,
    )
  }
  self.refresh_api_balance(dispatch, force=true, refreshed_expiry=expires_at)
}

///|
fn Model::handle_api_balance_expired(
  self : Model,
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  request : Int32,
  expires_at : String,
) -> (@cmd.Cmd, Model) {
  self.handle_api_balance_expired_at(
    dispatch,
    channel,
    request,
    expires_at,
    balance_now_ms().to_int64(),
  )
}

///|
/// Format one decimal amount to two fractional digits.
fn format_money_number(amount : Double) -> String {
  let cents = (amount * 100.0).round().to_int64()
  let sign = if cents < 0L { "-" } else { "" }
  let cents = cents.abs()
  let fraction = cents % 100L
  "\{sign}\{cents / 100L}.\{if fraction < 10L { "0" } else { "" }}\{fraction}"
}

///|
fn format_cny(amount : Double) -> String {
  "¥\{format_money_number(amount)}"
}

///|
/// Format available CNY credits while keeping positive sub-cent balances
/// visibly distinct from an exhausted zero balance.
fn format_credit_cny(amount : Double) -> String {
  if amount > 0.0 && (amount * 100.0).round().to_int64() == 0L {
    "<¥0.01"
  } else {
    format_cny(amount)
  }
}

///|
/// An amount as money: two decimals, with the symbol for CNY/USD and the ISO
/// code for anything else.
fn format_balance_amount(amount : @protocol.ApiBalanceAmount) -> String {
  let number = format_money_number(amount.amount)
  match amount.currency {
    "CNY" => "¥\{number}"
    "USD" => "$\{number}"
    currency => "\{number} \{currency}"
  }
}

///|
fn format_balance(balance : @protocol.ApiBalance) -> String {
  balance.amounts.map(format_balance_amount).join(" · ")
}

///|
fn quota_period_label(
  locale : @i18n.Locale,
  period : @protocol.ApiQuotaPeriod,
) -> String {
  let message : @settings.Message = match period {
    FiveHour => QuotaPeriodFiveHour
    Weekly => QuotaPeriodWeekly
    Monthly => QuotaPeriodMonthly
    Total => QuotaPeriodTotal
  }
  @settings.text(locale, message)
}

///|
extern "js" fn format_expiry_timestamp(
  value : String,
  locale : String,
) -> String =
  #| (value, locale) => {
  #|   const date = new Date(value);
  #|   if (!Number.isFinite(date.getTime())) return value;
  #|   return new Intl.DateTimeFormat(locale, { dateStyle: "medium", timeStyle: "short" }).format(date);
  #| }

///|
fn quota_window_exhausted(window : @protocol.ApiQuotaWindow) -> Bool {
  window.limit is Some(limit) && window.used >= limit
}

///|
fn format_quota(
  locale : @i18n.Locale,
  quota : @protocol.ApiQuota,
) -> (String, Bool) {
  if !quota.enabled {
    return (@settings.text(locale, QuotaDisabled), true)
  }
  let parts : Array[String] = []
  let mut credits_exhausted = false
  let mut cap_exhausted = false
  if quota.credits is Some(credits) {
    let amount = format_credit_cny(credits.available_cny)
    if credits.available_cny <= 0.0 {
      credits_exhausted = true
      parts.push(@settings.text(locale, QuotaAvailableCredits(amount)))
    } else if credits.next_expires_at is Some(timestamp) {
      let expiry = format_expiry_timestamp(timestamp, locale.tag())
      parts.push(
        @settings.text(locale, QuotaAvailableCreditsWithExpiry(amount, expiry)),
      )
    } else {
      parts.push(@settings.text(locale, QuotaAvailableCredits(amount)))
    }
  }
  for window in quota.windows {
    let label = quota_period_label(locale, window.period)
    match window.limit {
      Some(limit) => {
        if window.used >= limit {
          cap_exhausted = true
        }
        parts.push("\{label} \{format_cny(window.used)} / \{format_cny(limit)}")
      }
      None =>
        parts.push(
          "\{label} \{format_cny(window.used)} (\{@settings.text(locale, QuotaUnlimited)})",
        )
    }
  }
  let summary = parts.join(" · ")
  if credits_exhausted {
    ("\{summary} — \{@settings.text(locale, BalanceExhausted)}", true)
  } else if cap_exhausted {
    ("\{summary} — \{@settings.text(locale, QuotaLimitReached)}", true)
  } else {
    (summary, false)
  }
}

///|
/// The composer's warning for a BYOK provider balance, if one is due.
fn balance_warning(
  balance : @protocol.ApiBalance,
  provider : String,
) -> @settings.Message? {
  if !balance.available {
    return Some(ExhaustedBalanceNotice(provider))
  }
  let low = !balance.amounts.is_empty() &&
    balance.amounts.all(amount => {
      match amount.currency {
        "CNY" => amount.amount < LowBalanceCny
        "USD" => amount.amount < LowBalanceUsd
        _ => false
      }
    })
  if low {
    Some(LowBalanceNotice(provider, format_balance(balance)))
  } else {
    None
  }
}

///|
/// The composer's warning for a MoonBit 365 proxy quota, if one is due.
/// Checks access, available credits, and longest-lived spending caps first
/// (Credits -> Total -> Monthly -> Weekly -> FiveHour), matching
/// `openseek-api`'s admission order.
fn quota_warning(
  locale : @i18n.Locale,
  quota : @protocol.ApiQuota,
) -> @settings.Message? {
  if !quota.enabled {
    return Some(QuotaDisabledNotice)
  }
  if quota.credits is Some(credits) && credits.available_cny <= 0.0 {
    return Some(ExhaustedCreditsNotice)
  }
  for
    period in (
      [@protocol.Total, Monthly, Weekly, FiveHour] :
      Array[@protocol.ApiQuotaPeriod]) {
    if quota.windows.iter().find_first(w => w.period == period) is Some(window) &&
      quota_window_exhausted(window) {
      return Some(ExhaustedQuotaNotice(quota_period_label(locale, period)))
    }
  }
  let mut tightest : (@protocol.ApiQuotaPeriod, Double)? = None
  for window in quota.windows {
    if window.limit is Some(limit) {
      let remaining = limit - window.used
      if remaining < LowBalanceCny {
        match tightest {
          Some((_, best)) if remaining >= best => ()
          _ => tightest = Some((window.period, remaining))
        }
      }
    }
  }
  let credit_low = match quota.credits {
    Some(credits) if credits.available_cny < LowBalanceCny =>
      Some(credits.available_cny)
    _ => None
  }
  match (credit_low, tightest) {
    (Some(available), Some((_, cap_remaining))) if available <= cap_remaining =>
      Some(LowCreditsNotice(format_credit_cny(available)))
    (Some(available), None) =>
      Some(LowCreditsNotice(format_credit_cny(available)))
    (_, Some((period, cap_remaining))) =>
      Some(
        LowQuotaNotice(
          quota_period_label(locale, period),
          format_cny(cap_remaining),
        ),
      )
    (None, None) => None
  }
}

///|
/// The composer's balance or quota notice for the focused host, if one is due.
fn Model::balance_notice(self : Model) -> @composer.ContextComponent? {
  guard self.api_balance_queryable() && self.api_balance.reply() is Some(reply) else {
    return None
  }
  let warning = match reply {
    BalanceReported(balance) =>
      balance_warning(
        balance,
        if self.api_provider() is OpenRouter {
          "OpenRouter"
        } else {
          "DeepSeek"
        },
      )
    QuotaReported(quota) => quota_warning(self.locale, quota)
    BalanceUnsupported | BalanceFailed(_) => None
  }
  warning.map(message => {
    @composer.BalanceNotice(
      text=@settings.text(self.locale, message),
      button=@settings.text(self.locale, ViewBalance),
    )
  })
}

///|
/// The Settings row under the credential field. Kept in the DOM with `hidden`
/// when inapplicable so sibling inputs never shift index in Rabbita's vdom.
fn api_balance_row(
  dispatch : @cmd.Emit[Msg],
  model : ApiSettingsInput,
) -> @html.Html {
  let locale = model.locale
  let state = model.balance
  let (text, warning) = match state.reply() {
    None => (@settings.text(locale, CheckingBalance), false)
    Some(BalanceReported(balance)) =>
      if balance.available {
        (format_balance(balance), false)
      } else {
        let formatted = format_balance(balance)
        let detail = @settings.text(locale, BalanceExhausted)
        (
          if formatted.is_empty() {
            detail
          } else {
            "\{formatted} — \{detail}"
          },
          true,
        )
      }
    Some(QuotaReported(quota)) => format_quota(locale, quota)
    Some(BalanceUnsupported) =>
      if model.provider is OpenRouter {
        (@settings.text(locale, OpenRouterUncapped), false)
      } else {
        ("", false)
      }
    Some(BalanceFailed(message)) => (message, true)
  }
  let label = @settings.text(
    locale,
    if model.provider is MoonBit365 {
      Quota
    } else {
      Balance
    },
  )
  @ui.form_row(
    label,
    [
      @html.span(
        class=if warning { "form-row-status danger" } else { "form-row-status" },
        attrs=@html.Attrs::build().role("status"),
        text,
      ),
      @html.button(
        class="button secondary",
        type_="button",
        disabled=state.loading(),
        on_click=dispatch(RefreshApiBalance),
        if state.loading() {
          @settings.text(locale, CheckingBalance)
        } else {
          shell_text(locale, RefreshLabel)
        },
      ),
    ],
    desc?=if model.provider is OpenRouter {
      Some(@settings.text(locale, OpenRouterBalanceDescription))
    } else {
      None
    },
    hidden=!model.balance_queryable,
  )
}
