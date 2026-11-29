// The native half of external-link navigation. This command is registered
// directly on the Proton extension rather than in the shared API dispatcher,
// so it cannot be called through the relay WebSocket.

///|
priv suberror OpenExternalError {
  OpenExternalError(String)
}

///|
impl Show for OpenExternalError with fn output(self, logger) {
  match self {
    OpenExternalError(message) => logger.write_string(message)
  }
}

///|
/// The frontend and Proton both provide resolved URLs here, so a strict
/// lowercase allowlist is both sufficient and intentionally rejects every
/// local, app-owned, executable, or otherwise unknown scheme.
fn allowed_external_url(url : String) -> Bool {
  url =~ (re"^(?:https?://|mailto:)", after~) && !after.is_empty()
}

///|
/// Hand a URL to the system opener. The trusted toolbar command can also
/// open file URLs; native webpage popups retain the web-only default.
pub async fn open_external(
  payload : @protocol.ExternalLinkPayload,
  allow_file~ : Bool = false,
) -> @protocol.OpenExternalReply {
  guard allowed_external_url(payload.url) ||
    (allow_file && @uri.is_file_url(payload.url)) else {
    raise OpenExternalError("Blocked unsupported external link")
  }
  let code = @platform.open_url(payload.url) catch {
    error => raise OpenExternalError("Could not open external link: \{error}")
  }
  guard code == 0 else {
    raise OpenExternalError("Could not open external link")
  }
  { opened: true, }
}

///|
test "external link policy allows browser schemes only" {
  assert_true(allowed_external_url("https://example.com/docs"))
  assert_true(allowed_external_url("http://localhost:8080/"))
  assert_true(allowed_external_url("mailto:hello@example.com"))
  assert_false(allowed_external_url("javascript:alert(1)"))
  assert_false(allowed_external_url("file:///tmp/secret"))
  assert_false(allowed_external_url("proton://app/"))
  assert_false(allowed_external_url("https://"))
  assert_false(allowed_external_url("mailto:"))
  assert_false(allowed_external_url("HTTPS://example.com/"))
  assert_false(allowed_external_url("about:mailto:hello@example.com"))
}
