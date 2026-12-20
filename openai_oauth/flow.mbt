///|
const LoginTimeoutMs : Int32 = 300_000

///|
fn is_loopback_host(host : String) -> Bool {
  let lower = host.trim().to_lower()
  lower == "localhost" ||
  lower.has_prefix("localhost:") ||
  lower == "127.0.0.1" ||
  lower.has_prefix("127.0.0.1:") ||
  lower == "[::1]" ||
  lower.has_prefix("[::1]:")
}

///|
const LoginPageStyle : String =
  // language = htmlmixed
  #|<style>
  #|  :root { color-scheme: light dark; font-family: ui-sans-serif, system-ui, -apple-system, sans-serif; }
  #|  body { max-width: 28rem; margin: 6rem auto; padding: 2rem; border-radius: 10px;
  #|         border: 1px solid rgba(128,128,128,0.25); line-height: 1.5; }
  #|  h1 { margin: 0 0 0.75rem; font-size: 1.15rem; }
  #|  p { margin: 0.4rem 0; opacity: 0.8; font-size: 0.95rem; }
  #|</style>

///|
const LoginSuccessHtml : String = "<!doctype html><meta charset=\"utf-8\"><title>Signed in to OpenAI</title>" +
  LoginPageStyle +
  "<body><h1>Signed in to OpenAI</h1><p>Return to OpenSeek. You can close this tab.</p></body>"

///|
const LoginDeniedHtml : String = "<!doctype html><meta charset=\"utf-8\"><title>Sign-in cancelled</title>" +
  LoginPageStyle +
  "<body><h1>Sign-in cancelled</h1><p>No credentials were saved. You can close this tab.</p></body>"

///|
async fn respond_loopback_html(
  conn : @http.ServerConnection,
  code : Int32,
  reason : String,
  body : String,
) -> Unit {
  conn.send_response(code, reason, extra_headers={
    "Content-Type": "text/html; charset=utf-8",
    "Connection": "close",
  })
  conn.text.write(body)
  conn.end_response()
}

///|
priv enum LoopbackOutcome {
  Code(String)
  Denied(String)
  TimedOut
  Cancelled
}

///|
/// Controllable OpenAI OAuth PKCE login session supporting loopback callbacks,
/// manual redirect-URL/code fallback, and cancellation.
pub struct LoginSession {
  config : Config
  store_path : String
  priv verifier : String
  state : String
  authorize_url : String
  priv mut cancelled : Bool
  priv mut submitted : Bool
  priv cancel_queue : @async.Queue[Unit]
  priv manual_queue : @async.Queue[String]
}

///|
/// Prepare a fresh PKCE login session and generate its browser authorization URL.
pub fn LoginSession::new(
  config~ : Config = Config::default(),
  store_path~ : String,
) -> LoginSession raise OAuthError {
  let (verifier, challenge, state) = generate_pkce()
  let authorize_url = build_authorize_url(config~, challenge~, state~)
  {
    config,
    store_path,
    verifier,
    state,
    authorize_url,
    cancelled: false,
    submitted: false,
    cancel_queue: Queue(kind=Blocking(1)),
    manual_queue: Queue(kind=Blocking(1)),
  }
}

///|
/// Return the authorization URL to open in the system browser.
pub fn LoginSession::authorize_url(self : LoginSession) -> String {
  self.authorize_url
}

///|
/// Cancel an in-flight `wait_and_complete` call.
pub fn LoginSession::cancel(self : LoginSession) -> Unit {
  self.cancelled = true
  (self.cancel_queue.try_put(()) catch { _ => false }) |> ignore
}

///|
/// Deliver manually pasted redirect URL or authorization code into an in-flight
/// `wait_and_complete` call. Raises `OAuthError` immediately on invalid input.
pub fn LoginSession::submit_manual(
  self : LoginSession,
  input : String,
) -> Unit raise OAuthError {
  guard !self.cancelled else {
    raise OAuthError("OpenAI sign-in was cancelled")
  }
  guard !self.submitted else {
    raise OAuthError("sign-in callback is already being processed")
  }
  match parse_manual_input(input, expected_state=self.state) {
    Granted(code) => {
      self.submitted = true
      let queued = self.manual_queue.try_put(code) catch { _ => false }
      if !queued {
        raise OAuthError("sign-in callback is already being processed")
      }
    }
    Denied(reason) => raise OAuthError("OpenAI sign-in was declined: \{reason}")
    Invalid(reason) => raise OAuthError(reason)
  }
}

///|
/// Exchange `code` immediately and persist credentials without waiting on the
/// loopback server.
pub async fn LoginSession::complete_with_code(
  self : LoginSession,
  code : String,
) -> Credentials {
  guard !self.cancelled else {
    raise OAuthError("OpenAI sign-in was cancelled")
  }
  let creds = exchange_code(config=self.config, code~, verifier=self.verifier)
  save_credentials_unless_cancelled(path=self.store_path, creds, () => {
    self.cancelled || @async.is_being_cancelled()
  })
  creds
}

///|
/// Bind the local callback server on `127.0.0.1:<callback_port>` (if
/// `bind_loopback=true`), invoke `on_ready(authorize_url, listening)`, and wait
/// for either the browser redirect, `submit_manual`, `cancel`, or `timeout_ms`.
pub async fn LoginSession::wait_and_complete(
  self : LoginSession,
  bind_loopback~ : Bool = true,
  timeout_ms~ : Int32 = LoginTimeoutMs,
  on_ready~ : (String, Bool) -> Unit = (_, _) => (),
) -> Credentials {
  let server : @http.Server? = if bind_loopback {
    let addr = @socket.Addr::parse("127.0.0.1:\{self.config.callback_port}") catch {
      _ =>
        raise OAuthError("invalid callback port \{self.config.callback_port}")
    }
    Some(Server(addr, reuse_addr=true)) catch {
      _ => None
    }
  } else {
    None
  }
  defer (if server is Some(s) { s.close() })
  on_ready(self.authorize_url, server is Some(_))
  let mut outcome : LoopbackOutcome? = None
  @async.with_task_group(group => {
    async fn settle(next : LoopbackOutcome) -> Unit {
      if outcome is None {
        outcome = Some(next)
        group.return_immediately()
      }
    }
    group.spawn_bg(allow_failure=true, () => {
      if !self.cancelled {
        self.cancel_queue.get()
      }
      settle(Cancelled)
    })
    group.spawn_bg(allow_failure=true, () => {
      let code = self.manual_queue.get()
      settle(Code(code))
    })
    group.spawn_bg(allow_failure=true, () => {
      @async.sleep(timeout_ms)
      settle(TimedOut)
    })
    if server is Some(s) {
      group.spawn_bg(allow_failure=true, () => {
        s.run_forever((req, conn) => {
          let host_ok = match req.headers.get("host") {
            Some(host) => is_loopback_host(host)
            None => true
          }
          let parsed = if !(req.meth is Get) || !host_ok {
            Invalid("unsupported request")
          } else {
            parse_callback_target(req.path, expected_state=self.state)
          }
          match parsed {
            Granted(code) => {
              respond_loopback_html(conn, 200, "OK", LoginSuccessHtml) catch {
                _ => ()
              }
              settle(Code(code))
            }
            Denied(reason) => {
              respond_loopback_html(conn, 200, "OK", LoginDeniedHtml) catch {
                _ => ()
              }
              settle(Denied(reason))
            }
            Invalid(_) =>
              respond_loopback_html(conn, 404, "Not Found", "not found") catch {
                _ => ()
              }
          }
        })
      })
    }
  })
  match outcome {
    Some(Cancelled) | None => raise OAuthError("OpenAI sign-in was cancelled")
    Some(TimedOut) =>
      raise OAuthError("OpenAI sign-in timed out waiting for the browser")
    Some(Denied(reason)) =>
      raise OAuthError("OpenAI sign-in was declined: \{reason}")
    Some(Code(code)) => self.complete_with_code(code)
  }
}
