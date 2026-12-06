///|
const TokenRequestTimeoutMs : Int32 = 30_000

///|
type OAuthSecret = String

///|
/// Stored OpenAI OAuth credentials for ChatGPT Plus/Pro Responses API requests.
#derive(Debug(ignore=OAuthSecret), Eq)
pub(all) struct Credentials {
  access_token : OAuthSecret
  refresh_token : OAuthSecret
  expires_at_ms : Int64
  account_id : String
  email : String?
  plan_type : String?
}

///|
/// Non-secret OpenAI OAuth status safe to surface in Settings UI and CLI status.
#derive(Debug, Eq)
pub(all) struct AccountStatus {
  signed_in : Bool
  account_id : String?
  email : String?
  plan_type : String?
}

///|
/// Returns an empty signed-out status.
pub fn AccountStatus::signed_out() -> AccountStatus {
  { signed_in: false, account_id: None, email: None, plan_type: None, }
}

///|
/// Project non-secret display status from credentials.
pub fn Credentials::status(self : Credentials) -> AccountStatus {
  {
    signed_in: true,
    account_id: Some(self.account_id),
    email: self.email,
    plan_type: self.plan_type,
  }
}

///|
fn parse_expires_in_seconds(json : Json) -> Int64 raise OAuthError {
  match json {
    { "expires_in": Number(seconds, ..), .. } if seconds > 0.0 =>
      seconds.to_int64()
    _ => raise OAuthError("OpenAI OAuth token response is missing expires_in")
  }
}

///|
fn oauth_error_detail(json : Json, fallback : String) -> String {
  match json {
    { "error": String(err), "error_description": String(desc), .. } if !desc.is_blank() =>
      "\{err}: \{desc}"
    { "error": { "message": String(msg), .. }, .. } if !msg.is_blank() => msg
    { "error": String(err), .. } if !err.is_blank() => err
    { "message": String(msg), .. } if !msg.is_blank() => msg
    _ => fallback
  }
}

///|
fn parse_token_response(
  json : Json,
  fallback_refresh_token? : String,
  fallback_account_id? : String,
  fallback_email? : String,
  fallback_plan_type? : String,
) -> Credentials raise OAuthError {
  guard json is { "access_token": String(access_token), .. } &&
    !access_token.is_blank() else {
    raise OAuthError("OpenAI OAuth response is missing access_token")
  }
  let refresh_token = match json {
    { "refresh_token": String(token), .. } if !token.is_blank() => token
    _ =>
      match fallback_refresh_token {
        Some(token) if !token.is_blank() => token
        _ => raise OAuthError("OpenAI OAuth response is missing refresh_token")
      }
  }
  let expires_in_sec = parse_expires_in_seconds(json)
  let now_ms = @env.now().reinterpret_as_int64()
  let expires_at_ms = now_ms + expires_in_sec * 1000L
  // Extract account_id and metadata from access_token JWT, falling back to
  // id_token or prior claims when refreshing.
  let claims : JwtClaims? = Some(parse_jwt_claims(access_token)) catch {
    _ => None
  }
  let id_claims : JwtClaims? = match json {
    { "id_token": String(id_token), .. } if !id_token.is_blank() =>
      Some(parse_jwt_claims(id_token)) catch {
        _ => None
      }
    _ => None
  }
  let account_id = match (claims, id_claims, fallback_account_id) {
    (Some(c), _, _) => c.account_id
    (_, Some(c), _) => c.account_id
    (_, _, Some(id)) if !id.is_blank() => id
    _ => raise OAuthError("failed to extract chatgpt_account_id from token")
  }
  let email = match (claims, id_claims, fallback_email) {
    (Some({ email: Some(e), .. }), _, _) => Some(e)
    (_, Some({ email: Some(e), .. }), _) => Some(e)
    (_, _, Some(e)) => Some(e)
    _ => None
  }
  let plan_type = match (claims, id_claims, fallback_plan_type) {
    (Some({ plan_type: Some(p), .. }), _, _) => Some(p)
    (_, Some({ plan_type: Some(p), .. }), _) => Some(p)
    (_, _, Some(p)) => Some(p)
    _ => None
  }
  { access_token, refresh_token, expires_at_ms, account_id, email, plan_type, }
}

///|
async fn post_token_form(
  token_url : String,
  fields : Array[(String, String)],
) -> (Int32, Json) {
  let result = @async.with_timeout_opt(TokenRequestTimeoutMs, () => {
    @http.post_text(token_url, encode_form(fields), headers={
      "Accept": "application/json",
      "Content-Type": "application/x-www-form-urlencoded",
    }) catch {
      error =>
        raise OAuthTransientError("OpenAI OAuth request failed: \{error}")
    }
  })
  guard result is Some((response, body)) else {
    raise OAuthTransientError("OpenAI OAuth token request timed out")
  }
  let text = body.text() catch {
    error =>
      raise OAuthTransientError(
        "failed to read OpenAI OAuth response: \{error}",
      )
  }
  let json = @json.parse(text) catch {
    _ => {
      let message = "OpenAI OAuth returned HTTP \{response.code} with non-JSON body"
      if response.code == 429 || response.code >= 500 {
        raise OAuthTransientError(message)
      }
      raise OAuthError(message)
    }
  }
  (response.code, json)
}

///|
/// Exchange an OAuth authorization code and PKCE verifier for OpenAI credentials.
pub async fn exchange_code(
  config~ : Config = Config::default(),
  code~ : String,
  verifier~ : String,
) -> Credentials {
  let (status, json) = post_token_form(config.token_url, [
    ("grant_type", "authorization_code"),
    ("client_id", config.client_id),
    ("code", code),
    ("code_verifier", verifier),
    ("redirect_uri", config.redirect_uri),
  ])
  guard status >= 200 && status < 300 else {
    let detail = oauth_error_detail(json, "HTTP \{status}")
    let message = "OpenAI token exchange failed: \{detail}"
    if status == 429 || status >= 500 {
      raise OAuthTransientError(message)
    }
    raise OAuthError(message)
  }
  parse_token_response(json)
}

///|
/// Refresh expired or expiring OpenAI OAuth credentials using `refresh_token`.
pub async fn refresh_tokens(
  config~ : Config = Config::default(),
  refresh_token~ : String,
  fallback_account_id? : String,
  fallback_email? : String,
  fallback_plan_type? : String,
) -> Credentials {
  let (status, json) = post_token_form(config.token_url, [
    ("grant_type", "refresh_token"),
    ("refresh_token", refresh_token),
    ("client_id", config.client_id),
  ])
  guard status >= 200 && status < 300 else {
    if json is { "error": "invalid_grant", .. } {
      raise OAuthError(
        "OpenAI sign-in expired or was revoked; please sign in again",
      )
    }
    let detail = oauth_error_detail(json, "HTTP \{status}")
    let message = "OpenAI token refresh failed: \{detail}"
    if status == 429 || status >= 500 {
      raise OAuthTransientError(message)
    }
    raise OAuthError(message)
  }
  parse_token_response(
    json,
    fallback_refresh_token=refresh_token,
    fallback_account_id?,
    fallback_email?,
    fallback_plan_type?,
  )
}
