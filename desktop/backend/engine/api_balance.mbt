// The `settings.balance` query: ask the selected provider what the configured
// credential (or signed-in MoonBit 365 account) can still spend.

///|
const DeepseekBalanceUrl : String = "https://api.deepseek.com/user/balance"

///|
const OpenRouterKeyUrl : String = "https://openrouter.ai/api/v1/key"

///|
const ApiBalanceTimeoutMs : Int32 = 15_000

///|
priv enum BalanceTarget {
  DeepseekBalance(key~ : String)
  OpenRouterBalance(key~ : String)
  MoonBit365Quota(url~ : String, token~ : String)
}

///|
priv suberror MalformedBalance

///|
/// Ask the selected provider for the configured credential's remaining balance
/// or per-user MoonBit 365 proxy quota.
pub async fn api_balance(manager : EngineManager) -> @protocol.ApiBalanceReply {
  let settings = manager.settings_snapshot()
  let target : BalanceTarget? = match settings.provider {
    Deepseek =>
      match settings.provider_config(Deepseek).api_key {
        Some(key) => Some(DeepseekBalance(key~))
        None => @env.get("DEEPSEEK").map(key => DeepseekBalance(key~))
      }
    OpenRouter =>
      settings.provider_config(OpenRouter).api_key.map(key => {
        OpenRouterBalance(key~)
      })
    MoonBit365 =>
      match (manager.account_session)() {
        Some({ server_url, token, }) if !token.is_blank() =>
          Some(MoonBit365Quota(url=moonbit365_status_url(server_url), token~))
        _ => None
      }
    Glm | Custom => None
  }
  guard target is Some(target) else { return BalanceUnsupported }
  query_balance(target)
}

///|
async fn query_balance(target : BalanceTarget) -> @protocol.ApiBalanceReply {
  let (name, url, token) = match target {
    DeepseekBalance(key~) => ("DeepSeek", DeepseekBalanceUrl, key)
    OpenRouterBalance(key~) => ("OpenRouter", OpenRouterKeyUrl, key)
    MoonBit365Quota(url~, token~) => ("MoonBit 365", url, token)
  }
  let answer = @async.with_timeout_opt(ApiBalanceTimeoutMs, () => {
    let (response, data) = @http.get(url, headers={
      "Authorization": "Bearer \{token}",
      "Accept": "application/json",
    })
    (response, data.text())
  }) catch {
    error => return BalanceFailed("\{name} is unreachable: \{error}")
  }
  guard answer is Some((response, body)) else {
    return BalanceFailed(
      "\{name} is unreachable: no answer within \{ApiBalanceTimeoutMs / 1000}s",
    )
  }
  guard response.code == 200 else {
    return BalanceFailed("\{name} answered HTTP \{response.code}")
  }
  try {
    let json = @json.parse(body)
    match target {
      DeepseekBalance(..) => BalanceReported(parse_deepseek_balance(json))
      OpenRouterBalance(..) =>
        match parse_openrouter_balance(json) {
          Some(balance) => BalanceReported(balance)
          None => BalanceUnsupported
        }
      MoonBit365Quota(..) => parse_moonbit365_quota(json)
    }
  } catch {
    _ => BalanceFailed("\{name} answered an unexpected balance format")
  }
}

///|
/// `GET /user/balance`: `is_available` plus one entry per currency, whose
/// amounts are decimal strings.
fn parse_deepseek_balance(
  json : Json,
) -> @protocol.ApiBalance raise MalformedBalance {
  guard json
    is {
      "is_available": True
      | False as available,
      "balance_infos": Array(infos),
      ..
    } else {
    raise MalformedBalance
  }
  let amounts : Array[@protocol.ApiBalanceAmount] = []
  for info in infos {
    guard info
      is { "currency": String(currency), "total_balance": String(total), .. } else {
      raise MalformedBalance
    }
    let amount = @string.parse_double(total) catch {
      _ => raise MalformedBalance
    }
    amounts.push({ currency, amount, })
  }
  { available: available is True, amounts, }
}

///|
/// `GET /api/v1/key`: `limit_remaining` is what the key may still spend in
/// USD, or null when the key has no cap — then the remaining spend is the
/// account's credit, which an inference key cannot read.
fn parse_openrouter_balance(
  json : Json,
) -> @protocol.ApiBalance? raise MalformedBalance {
  guard json is { "data": Object(data), .. } else { raise MalformedBalance }
  match data.get("limit_remaining") {
    None | Some(Null) => None
    Some(Number(remaining, ..)) =>
      Some({
        available: remaining > 0.0,
        amounts: [{ currency: "USD", amount: remaining, }],
      })
    Some(_) => raise MalformedBalance
  }
}

///|
fn parse_cny_string_field(
  fields : Map[String, Json],
  key : String,
) -> Double raise MalformedBalance {
  guard fields.get(key) is Some(String(text)) else { raise MalformedBalance }
  let value = @string.parse_double(text) catch { _ => raise MalformedBalance }
  if value.is_nan() || value.is_inf() || value < 0.0 {
    raise MalformedBalance
  }
  value
}

///|
fn parse_optional_limit_field(
  fields : Map[String, Json],
  key : String,
) -> Double? raise MalformedBalance {
  match fields.get(key) {
    None | Some(Null) => None
    Some(Number(value, ..)) => Some(value)
    Some(_) => raise MalformedBalance
  }
}

///|
fn parse_ascii_digits(s : String, start : Int32, len : Int32) -> Int32? {
  if start + len > s.length() {
    return None
  }
  let mut value = 0
  for i in 0..<len {
    let unit = s.code_unit_at(start + i).to_int()
    if unit < '0'.to_int() || unit > '9'.to_int() {
      return None
    }
    value = value * 10 + (unit - '0'.to_int())
  }
  Some(value)
}

///|
fn days_in_month(year : Int32, month : Int32) -> Int32 {
  match month {
    1 | 3 | 5 | 7 | 8 | 10 | 12 => 31
    4 | 6 | 9 | 11 => 30
    2 =>
      if (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 {
        29
      } else {
        28
      }
    _ => 0
  }
}

///|
/// Validate RFC3339 timestamps (`YYYY-MM-DDTHH:MM:SS(.frac)?(Z|[+-]HH:MM)`).
fn is_valid_rfc3339_timestamp(s : String) -> Bool {
  let len = s.length()
  if len < 20 {
    return false
  }
  guard parse_ascii_digits(s, 0, 4) is Some(year) &&
    s.code_unit_at(4).to_int() == '-'.to_int() &&
    parse_ascii_digits(s, 5, 2) is Some(month) &&
    s.code_unit_at(7).to_int() == '-'.to_int() &&
    parse_ascii_digits(s, 8, 2) is Some(day) &&
    (
      s.code_unit_at(10).to_int() == 'T'.to_int() ||
      s.code_unit_at(10).to_int() == 't'.to_int()
    ) &&
    parse_ascii_digits(s, 11, 2) is Some(hour) &&
    s.code_unit_at(13).to_int() == ':'.to_int() &&
    parse_ascii_digits(s, 14, 2) is Some(minute) &&
    s.code_unit_at(16).to_int() == ':'.to_int() &&
    parse_ascii_digits(s, 17, 2) is Some(second) else {
    return false
  }
  if month < 1 ||
    month > 12 ||
    day < 1 ||
    day > days_in_month(year, month) ||
    hour > 23 ||
    minute > 59 ||
    second > 60 {
    return false
  }
  let mut idx = 19
  if idx < len && s.code_unit_at(idx).to_int() == '.'.to_int() {
    idx += 1
    let frac_start = idx
    while idx < len {
      let unit = s.code_unit_at(idx).to_int()
      if unit >= '0'.to_int() && unit <= '9'.to_int() {
        idx += 1
      } else {
        break
      }
    }
    if idx == frac_start {
      return false
    }
  }
  if idx >= len {
    return false
  }
  let tz = s.code_unit_at(idx).to_int()
  if tz == 'Z'.to_int() || tz == 'z'.to_int() {
    return idx + 1 == len
  }
  if tz == '+'.to_int() || tz == '-'.to_int() {
    guard idx + 6 == len &&
      parse_ascii_digits(s, idx + 1, 2) is Some(tz_hour) &&
      s.code_unit_at(idx + 3).to_int() == ':'.to_int() &&
      parse_ascii_digits(s, idx + 4, 2) is Some(tz_min) else {
      return false
    }
    return tz_hour <= 23 && tz_min <= 59
  }
  false
}

///|
fn parse_optional_expiry_field(
  fields : Map[String, Json],
  key : String,
) -> String? raise MalformedBalance {
  match fields.get(key) {
    None | Some(Null) => None
    Some(String(text)) if is_valid_rfc3339_timestamp(text) => Some(text)
    Some(_) => raise MalformedBalance
  }
}

///|
/// `GET /v1/deepseek/status`: per-user proxy enablement, optional credit grant
/// balance, and CNY usage/limits across the rolling 5-hour, weekly, monthly,
/// and total windows.
fn parse_moonbit365_quota(
  json : Json,
) -> @protocol.ApiBalanceReply raise MalformedBalance {
  guard json is Object(fields) else { raise MalformedBalance }
  let enabled = match fields.get("enabled") {
    Some(True) => true
    Some(False) => false
    _ => raise MalformedBalance
  }
  if !enabled {
    return QuotaReported({ enabled: false, credits: None, windows: [], })
  }
  let configured = match fields.get("configured") {
    Some(True) => true
    Some(False) => false
    _ => raise MalformedBalance
  }
  if !configured {
    let reason = match fields.get("config_error") {
      Some(String("key_unreadable")) => "MoonBit 365 proxy is unavailable"
      _ => "MoonBit 365 proxy is not configured"
    }
    return BalanceFailed(reason)
  }
  let credits_enabled = match fields.get("credits_enabled") {
    None | Some(False) => false
    Some(True) => true
    Some(_) => raise MalformedBalance
  }
  let credits : @protocol.ApiCreditBalance? = if credits_enabled {
    Some({
      available_cny: parse_cny_string_field(fields, "available_credits_cny"),
      next_expires_at: parse_optional_expiry_field(fields, "next_expires_at"),
    })
  } else {
    None
  }
  let five_hour_used = parse_cny_string_field(fields, "five_hour_used_cny")
  let five_hour_limit = parse_optional_limit_field(
    fields, "five_hour_limit_cny",
  )
  let weekly_used = parse_cny_string_field(fields, "weekly_used_cny")
  let weekly_limit = parse_optional_limit_field(fields, "weekly_limit_cny")
  let monthly_used = parse_cny_string_field(fields, "monthly_used_cny")
  let monthly_limit = parse_optional_limit_field(fields, "monthly_limit_cny")
  let total_used = parse_cny_string_field(fields, "total_used_cny")
  let total_limit = parse_optional_limit_field(fields, "total_limit_cny")
  let windows : Array[@protocol.ApiQuotaWindow] = []
  let candidates : Array[(@protocol.ApiQuotaPeriod, Double, Double?)] = [
    (FiveHour, five_hour_used, five_hour_limit),
    (Weekly, weekly_used, weekly_limit),
    (Monthly, monthly_used, monthly_limit),
    (Total, total_used, total_limit),
  ]
  for entry in candidates {
    let (period, used, limit) = entry
    if limit is Some(_) {
      windows.push({ period, used, limit, })
    }
  }
  // Keep the uncapped monthly window on the wire so revision-19 frontends that
  // ignore `credits` still render a non-empty summary; credit-aware frontends
  // hide uncapped fallback windows when `credits` is present.
  if windows.is_empty() {
    windows.push({ period: Monthly, used: monthly_used, limit: None, })
  }
  QuotaReported({ enabled: true, credits, windows, })
}
