// Account deletion (`DELETE /v2/auth/account`) for the signed-in account.

///|
fn parse_error_code(body : String) -> String? {
  guard (@json.parse(body) catch { _ => return None }) is Object(fields) else {
    return None
  }
  match fields.get("error") {
    Some(String(message)) if !message.is_empty() => Some(message)
    _ => None
  }
}

///|
fn parse_retry_after(headers : @http.Headers) -> Int32? {
  guard headers.get("retry-after") is Some(raw) else { return None }
  let parsed = @string.parse_int(raw.trim()) catch { _ => return None }
  if parsed >= 0 {
    Some(parsed)
  } else {
    None
  }
}

///|
async fn AuthStore::retire_session_capturing_error(
  self : AuthStore,
  token : String,
) -> String? {
  try {
    self.clear_local_session(token~)
    None
  } catch {
    AuthError(message) => Some(message)
    error => Some("\{error}")
  }
}

///|
/// Request account deletion for `expected_user_id` via `DELETE /v2/auth/account`.
/// Only `202` (accepted) and `401` (already revoked/expired) clear local
/// credentials; `403 reauthentication_required`, `503 account_busy`, and
/// `503 account deletion unavailable` retain the existing session.
pub async fn AuthStore::delete_account(
  self : AuthStore,
  expected_user_id~ : String,
) -> @protocol.AccountDeleteReply {
  guard !self.sign_in_active else { return Failed("a sign-in is in progress") }
  guard self.session is Some(session) else {
    return Unauthorized(cleanup_error=None)
  }
  guard session.account.user.user_id == expected_user_id else {
    return Failed("the signed-in account changed; confirm deletion again")
  }
  let (response, body) = match
    @async.with_timeout_opt(RevokeTimeoutMs, () => {
      @http.request_binary(
        Delete,
        "\{session.server_url}/v2/auth/account",
        b"",
        headers={ "Authorization": "Bearer \{session.account.token}" },
      ) catch {
        error => raise AuthError("account deletion request failed: \{error}")
      }
    }) {
    Some(reply) => reply
    None => return TimedOut
  }
  let text = @utf8.decode_lossy(body.binary(), ignore_bom=true)
  match response.code {
    202 =>
      Deleting(
        cleanup_error=self.retire_session_capturing_error(session.account.token),
      )
    401 =>
      Unauthorized(
        cleanup_error=self.retire_session_capturing_error(session.account.token),
      )
    403 =>
      match parse_error_code(text) {
        Some("reauthentication_required") => ReauthenticationRequired
        Some(message) => Failed(message)
        None => Failed("account deletion answered HTTP 403")
      }
    503 =>
      match parse_error_code(text) {
        Some("account_busy") =>
          Busy(retry_after_seconds=parse_retry_after(response.headers))
        Some("account deletion unavailable") => Unavailable
        Some(message) => Failed(message)
        None => Failed("account deletion answered HTTP 503")
      }
    code =>
      match parse_error_code(text) {
        Some(message) => Failed(message)
        None => Failed("account deletion answered HTTP \{code}")
      }
  }
}
