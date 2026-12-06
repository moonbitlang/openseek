///|
const OpenAIAuthClaimKey : String = "https://api.openai.com/auth"

///|
/// Claims extracted from an OpenAI OAuth JWT access or ID token.
#derive(Debug, Eq)
pub(all) struct JwtClaims {
  account_id : String
  email : String?
  plan_type : String?
}

///|
/// Result of parsing a loopback OAuth callback request or manually pasted input.
#derive(Debug, Eq)
pub(all) enum CallbackParse {
  Granted(String)
  Denied(String)
  Invalid(String)
}

///|
/// Encode bytes using unpadded URL-safe Base64 (RFC 4648 Section 5).
fn base64url_encode(bytes : Bytes) -> String {
  let standard = @base64.encode(bytes, padding=false)
  let out = StringBuilder()
  for ch in standard {
    out.write_char(
      match ch {
        '+' => '-'
        '/' => '_'
        ch => ch
      },
    )
  }
  out.to_string()
}

///|
/// Decode unpadded or padded URL-safe Base64 into raw bytes.
fn base64url_decode(input : String) -> Bytes raise OAuthError {
  let standard = StringBuilder()
  for ch in input {
    standard.write_char(
      match ch {
        '-' => '+'
        '_' => '/'
        ch => ch
      },
    )
  }
  let rem = input.length() % 4
  if rem == 2 {
    standard.write_string("==")
  } else if rem == 3 {
    standard.write_char('=')
  } else if rem == 1 {
    raise OAuthError("invalid base64url length in JWT payload")
  }
  @base64.decode(standard.to_string()) catch {
    _ => raise OAuthError("failed to decode base64url JWT payload")
  }
}

///|
/// Percent-encode one query or form component according to RFC 3986 unreserved rules.
fn form_encode_component(text : String) -> String {
  let out = StringBuilder()
  for b in @utf8.encode(text) {
    let n = b.to_int()
    if (n >= 65 && n <= 90) ||
      (n >= 97 && n <= 122) ||
      (n >= 48 && n <= 57) ||
      n == 45 ||
      n == 46 ||
      n == 95 ||
      n == 126 {
      out.write_char(n.unsafe_to_char())
    } else {
      let hex = n.to_string(radix=16).to_upper().pad_start(2, '0')
      out.write_string("%\{hex}")
    }
  }
  out.to_string()
}

///|
/// Encode key/value pairs as `application/x-www-form-urlencoded`.
fn encode_form(fields : Array[(String, String)]) -> String {
  fields
  .map(pair => {
    form_encode_component(pair.0) + "=" + form_encode_component(pair.1)
  })
  .join("&")
}

///|
fn hex_nibble(ch : Char) -> Int32? {
  if ch >= '0' && ch <= '9' {
    Some(ch.to_int() - '0'.to_int())
  } else if ch >= 'a' && ch <= 'f' {
    Some(ch.to_int() - 'a'.to_int() + 10)
  } else if ch >= 'A' && ch <= 'F' {
    Some(ch.to_int() - 'A'.to_int() + 10)
  } else {
    None
  }
}

///|
/// Decode percent-encoded (and `+`-space) query string values.
fn decode_query_value(text : StringView) -> String {
  let chars = text.iter().collect()
  let bytes : Array[Byte] = []
  let mut i = 0
  while i < chars.length() {
    let ch = chars[i]
    if ch == '+' {
      bytes.push(b' ')
      i += 1
    } else if ch == '%' && i + 2 < chars.length() {
      match (hex_nibble(chars[i + 1]), hex_nibble(chars[i + 2])) {
        (Some(hi), Some(lo)) => {
          bytes.push(((hi << 4) | lo).to_byte())
          i += 3
        }
        _ => {
          for b in @utf8.encode(ch.to_string()) {
            bytes.push(b)
          }
          i += 1
        }
      }
    } else {
      for b in @utf8.encode(ch.to_string()) {
        bytes.push(b)
      }
      i += 1
    }
  }
  @utf8.decode(Bytes::from_array(bytes)) catch {
    _ => text.to_owned()
  }
}

///|
/// Compute the RFC 7636 S256 PKCE code challenge for `verifier`.
pub fn pkce_challenge(verifier : String) -> String {
  let digest = Bytes::from_array(@crypto.sha256(@utf8.encode(verifier)))
  base64url_encode(digest)
}

///|
/// Generate cryptographic PKCE `(verifier, challenge, state)` parameters.
pub fn generate_pkce() -> (String, String, String) raise OAuthError {
  guard @env.rand(32) is Some(verifier_bytes) else {
    raise OAuthError("no OS entropy available for OAuth PKCE")
  }
  guard @env.rand(16) is Some(state_bytes) else {
    raise OAuthError("no OS entropy available for OAuth state")
  }
  let verifier = base64url_encode(verifier_bytes)
  let challenge = pkce_challenge(verifier)
  let state = @crypto.bytes_to_hex_string(state_bytes)
  (verifier, challenge, state)
}

///|
/// Construct the OpenAI OAuth PKCE browser authorization URL.
pub fn build_authorize_url(
  config~ : Config = Config::default(),
  challenge~ : String,
  state~ : String,
) -> String {
  let query = encode_form([
    ("response_type", "code"),
    ("client_id", config.client_id),
    ("redirect_uri", config.redirect_uri),
    ("scope", config.scope),
    ("code_challenge", challenge),
    ("code_challenge_method", "S256"),
    ("state", state),
    ("id_token_add_organizations", "true"),
    ("codex_cli_simplified_flow", "true"),
    ("originator", config.originator),
  ])
  "\{config.authorize_url}?\{query}"
}

///|
fn parse_query_params(query : StringView) -> Map[String, String] {
  let params : Map[String, String] = Map([])
  for pair in query.split("&") {
    if pair.is_empty() {
      continue
    }
    let (key, value) = match pair.split_once("=") {
      Some((key, value)) => (decode_query_value(key), decode_query_value(value))
      None => (decode_query_value(pair), "")
    }
    params[key] = value
  }
  params
}

///|
fn constant_time_equal(a : String, b : String) -> Bool {
  let a_bytes = @utf8.encode(a)
  let b_bytes = @utf8.encode(b)
  if a_bytes.length() != b_bytes.length() {
    return false
  }
  let mut diff : Byte = 0
  for i in 0..<a_bytes.length() {
    diff = diff | (a_bytes[i] ^ b_bytes[i])
  }
  diff == 0
}

///|
fn parse_callback_query(
  query : String,
  expected_state~ : String,
  missing_code_message~ : String,
) -> CallbackParse {
  let params = parse_query_params(query)
  guard params.get("state") is Some(state) &&
    constant_time_equal(state, expected_state) else {
    return Invalid("OAuth state mismatch")
  }
  if params.get("error") is Some(error_) && !error_.is_blank() {
    let detail = match params.get("error_description") {
      Some(desc) if !desc.is_blank() => "\{error_}: \{desc}"
      _ => error_
    }
    return Denied(detail)
  }
  match params.get("code") {
    Some(code) if !code.is_blank() => Granted(code.trim().to_owned())
    _ => Invalid(missing_code_message)
  }
}

///|
/// Parse an incoming HTTP loopback request target such as
/// `/auth/callback?code=...&state=...`.
pub fn parse_callback_target(
  target : String,
  expected_state~ : String,
) -> CallbackParse {
  let (path, query) = match target.split_once("?") {
    Some((path, query)) => (path, query)
    None => (target, "")
  }
  guard path == "/auth/callback" else { return Invalid("unexpected path") }
  parse_callback_query(
    query.to_owned(),
    expected_state~,
    missing_code_message="missing authorization code",
  )
}

///|
/// Parse manually pasted OAuth callback input (full redirect URL, query string,
/// `code#state`, or a bare authorization code) following Pi's fallback UX.
pub fn parse_manual_input(
  input : String,
  expected_state~ : String,
) -> CallbackParse {
  let trimmed = input.trim().to_owned()
  if trimmed.is_empty() {
    return Invalid("paste the redirect URL or authorization code")
  }
  // Full URL or path+query: validate callback path (when present) and extract
  // the query portion before any fragment.
  if trimmed.split_once("?") is Some((prefix, after_q)) {
    if !prefix.is_empty() && !prefix.has_suffix("/auth/callback") {
      return Invalid("unexpected callback URL path")
    }
    let query = match after_q.split_once("#") {
      Some((q, _)) => q.to_owned()
      None => after_q.to_owned()
    }
    return parse_callback_query(
      query,
      expected_state~,
      missing_code_message="redirect URL does not contain an authorization code",
    )
  }
  // Bare `code=...&state=...` query fragment (strip any trailing `#fragment`).
  if trimmed.contains("code=") || trimmed.contains("error=") {
    let query = match trimmed.split_once("#") {
      Some((q, _)) => q.to_owned()
      None => trimmed
    }
    return parse_callback_query(
      query,
      expected_state~,
      missing_code_message="input does not contain an authorization code",
    )
  }
  // `code#state` form.
  if trimmed.split_once("#") is Some((code, state)) {
    if state.is_empty() ||
      !constant_time_equal(state.to_owned(), expected_state) {
      return Invalid("OAuth state mismatch")
    }
    let code = code.trim().to_owned()
    if code.is_empty() {
      return Invalid("authorization code is empty")
    }
    return Granted(code)
  }
  // Bare authorization code: reject malformed URLs or query fragments so a
  // truncated paste surfaces a validation error instead of consuming the session.
  if trimmed.any(ch => ch.is_whitespace() || ch.is_control()) {
    return Invalid("authorization code must not contain whitespace")
  }
  if trimmed.contains("://") ||
    trimmed.contains("/") ||
    trimmed.contains("=") ||
    trimmed.contains("&") {
    return Invalid(
      "paste the full redirect URL with code and state, or an authorization code",
    )
  }
  Granted(trimmed)
}

///|
/// Decode the payload segment of a JWT and extract `chatgpt_account_id` plus
/// optional display metadata (`email`, `chatgpt_plan_type`).
pub fn parse_jwt_claims(jwt : String) -> JwtClaims raise OAuthError {
  let parts = jwt.split(".").collect()
  guard parts.length() == 3 else {
    raise OAuthError("invalid JWT format in OpenAI OAuth token")
  }
  let payload_bytes = base64url_decode(parts[1].to_owned())
  let payload_text = @utf8.decode(payload_bytes) catch {
    _ => raise OAuthError("invalid UTF-8 in JWT payload")
  }
  let json = @json.parse(payload_text) catch {
    error => raise OAuthError("invalid JSON in JWT payload: \{error}")
  }
  guard json is Object(root) else {
    raise OAuthError("JWT payload is not a JSON object")
  }
  let auth_claim = match root.get(OpenAIAuthClaimKey) {
    Some(Object(claim)) => claim
    _ => raise OAuthError("JWT payload missing \{OpenAIAuthClaimKey} claim")
  }
  let account_id = match auth_claim.get("chatgpt_account_id") {
    Some(String(id)) if !id.is_blank() => id
    _ => raise OAuthError("JWT payload missing chatgpt_account_id")
  }
  let email = match root.get("email") {
    Some(String(v)) if !v.is_blank() => Some(v)
    _ =>
      match root.get("https://api.openai.com/profile") {
        Some(Object(profile)) =>
          match profile.get("email") {
            Some(String(v)) if !v.is_blank() => Some(v)
            _ => None
          }
        _ => None
      }
  }
  let plan_type = match auth_claim.get("chatgpt_plan_type") {
    Some(String(v)) if !v.is_blank() => Some(v)
    _ => None
  }
  { account_id, email, plan_type, }
}
