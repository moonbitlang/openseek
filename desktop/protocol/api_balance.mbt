///|
/// One currency's spendable amount on a provider account (or, for a key with
/// its own spending cap, what is left under that cap).
#derive(Debug, Eq)
pub(all) struct ApiBalanceAmount {
  currency : String
  amount : Double
}

///|
/// What a BYOK provider reports for the configured key. `available` is the
/// provider's own verdict on whether requests can still be paid for; the
/// amounts are what Settings displays.
#derive(Debug, Eq)
pub(all) struct ApiBalance {
  available : Bool
  amounts : Array[ApiBalanceAmount]
}

///|
/// One billing window enforced by the MoonBit 365 DeepSeek proxy.
#derive(Debug, Eq)
pub(all) enum ApiQuotaPeriod {
  FiveHour
  Weekly
  Monthly
  Total
}

///|
/// CNY usage and optional spending cap for one MoonBit 365 quota window.
#derive(Debug, Eq)
pub(all) struct ApiQuotaWindow {
  period : ApiQuotaPeriod
  used : Double
  limit : Double?
}

///|
/// Available credit balance and earliest active expiry when the MoonBit 365
/// proxy enforces per-user credit grants.
#derive(Debug, Eq)
pub(all) struct ApiCreditBalance {
  available_cny : Double
  next_expires_at : String?
}

///|
/// Per-user MoonBit 365 proxy access, optional credit balance, and CNY spending
/// cap windows from `GET /v1/deepseek/status`.
#derive(Debug, Eq)
pub(all) struct ApiQuota {
  enabled : Bool
  credits : ApiCreditBalance?
  windows : Array[ApiQuotaWindow]
}

///|
/// The `settings.balance` reply. A failed query is a typed reply rather than
/// a raised error so its reason survives transports that redact raised
/// errors.
#derive(Debug, Eq)
pub(all) enum ApiBalanceReply {
  BalanceReported(ApiBalance)
  QuotaReported(ApiQuota)
  // The selected provider (or this key) has no balance query: GLM, a
  // generic custom endpoint, an OpenRouter key without a spending cap, or
  // no credential yet.
  BalanceUnsupported
  BalanceFailed(String)
}

///|
pub impl FromJson for ApiBalanceAmount with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "API balance amount")
  {
    currency: object.required_string("currency"),
    amount: @json.from_json(
      object.required_json("amount"),
      path=path.add_key("amount"),
    ),
  }
}

///|
pub impl ToJson for ApiBalanceAmount with fn to_json(self) {
  { "currency": Json(self.currency), "amount": Json(self.amount) }
}

///|
pub impl FromJson for ApiQuotaPeriod with fn from_json(json, path) {
  match json {
    String("five_hour") => FiveHour
    String("weekly") => Weekly
    String("monthly") => Monthly
    String("total") => Total
    _ =>
      raise JsonDecodeError(
        (path, "expected five_hour, weekly, monthly or total"),
      )
  }
}

///|
pub impl ToJson for ApiQuotaPeriod with fn to_json(self) {
  match self {
    FiveHour => "five_hour"
    Weekly => "weekly"
    Monthly => "monthly"
    Total => "total"
  }
}

///|
pub impl FromJson for ApiQuotaWindow with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "API quota window")
  let period : ApiQuotaPeriod = @json.from_json(
    object.required_json("period"),
    path=path.add_key("period"),
  )
  let used : Double = @json.from_json(
    object.required_json("used"),
    path=path.add_key("used"),
  )
  let limit : Double? = match object.optional_json("limit") {
    None => None
    Some(value) => Some(@json.from_json(value, path=path.add_key("limit")))
  }
  { period, used, limit, }
}

///|
pub impl ToJson for ApiQuotaWindow with fn to_json(self) {
  let fields : Map[String, Json] = {
    "period": self.period.to_json(),
    "used": Json(self.used),
  }
  if self.limit is Some(limit) {
    fields["limit"] = Json(limit)
  }
  Json::object(fields)
}

///|
pub impl FromJson for ApiCreditBalance with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "API credit balance")
  {
    available_cny: @json.from_json(
      object.required_json("available_cny"),
      path=path.add_key("available_cny"),
    ),
    next_expires_at: object.optional_string("next_expires_at"),
  }
}

///|
pub impl ToJson for ApiCreditBalance with fn to_json(self) {
  let fields : Map[String, Json] = { "available_cny": Json(self.available_cny) }
  if self.next_expires_at is Some(expires_at) {
    fields["next_expires_at"] = Json(expires_at)
  }
  Json::object(fields)
}

///|
pub impl FromJson for ApiBalanceReply with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "API balance reply")
  match object.required_string("status") {
    "reported" =>
      BalanceReported({
        available: object.required_bool("available"),
        amounts: object.required_array_of("amounts"),
      })
    "quota" =>
      QuotaReported({
        enabled: object.required_bool("enabled"),
        credits: match object.optional_json("credits") {
          None => None
          Some(value) =>
            Some(@json.from_json(value, path=path.add_key("credits")))
        },
        windows: object.required_array_of("windows"),
      })
    "unsupported" => BalanceUnsupported
    "failed" => BalanceFailed(object.required_string("message"))
    _ =>
      raise JsonDecodeError(
        (
          path.add_key("status"),
          "expected reported, quota, unsupported or failed",
        ),
      )
  }
}

///|
pub impl ToJson for ApiBalanceReply with fn to_json(self) {
  match self {
    BalanceReported(balance) =>
      {
        "status": "reported",
        "available": Json(balance.available),
        "amounts": Json(balance.amounts.map(amount => amount.to_json())),
      }
    QuotaReported(quota) => {
      let fields : Map[String, Json] = {
        "status": "quota",
        "enabled": Json(quota.enabled),
        "windows": Json(quota.windows.map(window => window.to_json())),
      }
      if quota.credits is Some(credits) {
        fields["credits"] = credits.to_json()
      }
      Json::object(fields)
    }
    BalanceUnsupported => { "status": "unsupported" }
    BalanceFailed(message) => { "status": "failed", "message": Json(message) }
  }
}

///|
pub extend ApiBalanceAmount with Debug::{to_repr}

///|
pub extend ApiBalanceAmount with Eq::{equal, not_equal}

///|
pub extend ApiBalanceAmount with FromJson::{from_json}

///|
pub extend ApiBalanceAmount with ToJson::{to_json}

///|
pub extend ApiBalance with Debug::{to_repr}

///|
pub extend ApiBalance with Eq::{equal, not_equal}

///|
pub extend ApiQuotaPeriod with Debug::{to_repr}

///|
pub extend ApiQuotaPeriod with Eq::{equal, not_equal}

///|
pub extend ApiQuotaPeriod with FromJson::{from_json}

///|
pub extend ApiQuotaPeriod with ToJson::{to_json}

///|
pub extend ApiQuotaWindow with Debug::{to_repr}

///|
pub extend ApiQuotaWindow with Eq::{equal, not_equal}

///|
pub extend ApiQuotaWindow with FromJson::{from_json}

///|
pub extend ApiQuotaWindow with ToJson::{to_json}

///|
pub extend ApiCreditBalance with Debug::{to_repr}

///|
pub extend ApiCreditBalance with Eq::{equal, not_equal}

///|
pub extend ApiCreditBalance with FromJson::{from_json}

///|
pub extend ApiCreditBalance with ToJson::{to_json}

///|
pub extend ApiQuota with Debug::{to_repr}

///|
pub extend ApiQuota with Eq::{equal, not_equal}

///|
pub extend ApiBalanceReply with Debug::{to_repr}

///|
pub extend ApiBalanceReply with Eq::{equal, not_equal}

///|
pub extend ApiBalanceReply with FromJson::{from_json}

///|
pub extend ApiBalanceReply with ToJson::{to_json}
