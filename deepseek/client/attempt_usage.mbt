///|
/// One HTTP attempt, not one SSE chunk or one logical chat. Reports are
/// cumulative; a missing or invalid snapshot cannot erase an earlier one.
priv struct AttemptUsage {
  mut latest : @deepseek.Usage?
}

///|
fn AttemptUsage::observe(
  self : Self,
  raw : Json,
  responses~ : Bool = false,
) -> Unit {
  guard raw is Object(fields) else { return }
  let (input, output) = if responses {
    ("input_tokens", "output_tokens")
  } else {
    ("prompt_tokens", "completion_tokens")
  }
  // The response decoder supplies zeros for absent fields. Check the wire
  // counters first so {} and missing usage are not explicit zero reports.
  fn valid(counter : Json?) -> Bool {
    match counter {
      None => true
      Some(Number(n, ..)) =>
        n >= 0 && n <= 2_147_483_647 && n.to_int().to_double() == n
      _ => false
    }
  }
  guard valid(fields.get(input)) &&
    valid(fields.get(output)) &&
    valid(fields.get("total_tokens")) else {
    return
  }
  if responses {
    if fields.get("input_tokens_details") is Some(Object(details)) &&
      !valid(details.get("cached_tokens")) {
      return
    }
  } else if !valid(fields.get("prompt_cache_hit_tokens")) ||
    !valid(fields.get("prompt_cache_miss_tokens")) {
    return
  }
  let usage = match
    (fields.get("total_tokens"), fields.get(input), fields.get(output)) {
    (Some(_), _, _) => raw
    (None, Some(Number(a, ..)), Some(Number(b, ..))) if a + b <= 2_147_483_647 => {
      let counts = fields.copy()
      counts["total_tokens"] = Json(a + b)
      Json::object(counts)
    }
    _ => return
  }
  let normalized = if responses {
    decode_responses_usage_json(usage).unwrap_or(null)
  } else {
    usage
  }
  // Observation must not turn a provider failure into a decoding failure.
  let report : @deepseek.Usage = @json.from_json(normalized) catch {
    _ => return
  }
  self.latest = Some(report)
}

///|
/// A non-2xx response can still carry usage. Only inspect the body already
/// read for diagnostics and preserve the original HTTP error verbatim.
fn AttemptUsage::observe_error(
  self : Self,
  text : String,
  responses~ : Bool = false,
) -> Unit {
  let json = @json.parse(text) catch { _ => return }
  if json is { "usage": usage, .. } {
    self.observe(usage, responses~)
  }
}
