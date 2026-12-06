///|
const LoginTimeoutMs : Int32 = 300_000

///|
const LoginPageStyle : String =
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
  FromBrowser(String, @http.ServerConnection)
  FromManual(String)
  TimedOut
  Cancelled
}

///|
async fn accept_loopback_callback(
  server : @http.Server,
  expected_state~ : String,
) -> (String, @http.ServerConnection) {
  for ;; {
    let conn = server.accept()
    let outcome = try {
      errdefer conn.close()
      let req = conn.read_request()
      let parsed = parse_callback_target(req.path, expected_state~)
      match parsed {
        Granted(_) => ()
        Denied(_) => respond_loopback_html(conn, 200, "OK", LoginDeniedHtml)
        Invalid(_) => respond_loopback_html(conn, 404, "Not Found", "not found")
      }
      parsed
    } catch {
      _ => continue
    }
    match outcome {
      Granted(code) => return (code, conn)
      Denied(reason) => {
        conn.close()
        raise OAuthError("OpenAI sign-in was declined: \{reason}")
      }
      Invalid(_) => {
        conn.close()
        continue
      }
    }
  }
}

///|
/// Controllable OpenAI OAuth PKCE login session supporting loopback callbacks,
/// manual redirect-URL/code fallback, and cancellation.
pub struct LoginSession {
  config : Config
  store_path : String
  verifier : String
  state : String
  authorize_url : String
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
    cancel_queue: Queue(kind=Blocking(1)),
    manual_queue: Queue(kind=Blocking(4)),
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
  (self.cancel_queue.try_put(()) catch { _ => false }) |> ignore
}

///|
/// Deliver manually pasted redirect URL or authorization code into an in-flight
/// `wait_and_complete` call. Raises `OAuthError` immediately on invalid input.
pub fn LoginSession::submit_manual(
  self : LoginSession,
  input : String,
) -> Unit raise OAuthError {
  match parse_manual_input(input, expected_state=self.state) {
    Granted(code) => {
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
/// loopback server. Useful for headless/CLI flows that already read the pasted
/// callback input directly.
pub async fn LoginSession::complete_with_code(
  self : LoginSession,
  code : String,
) -> Credentials {
  let creds = exchange_code(config=self.config, code~, verifier=self.verifier)
  save_credentials(path=self.store_path, creds)
  creds
}

///|
/// Bind the loopback callback server (if `bind_loopback=true`), invoke
/// `on_ready(authorize_url, listening)`, and wait until either the browser
/// redirects to `127.0.0.1:<callback_port>/auth/callback`, `submit_manual` is
/// called, `cancel` is triggered, or `timeout_ms` expires.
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
    Some(Server(addr)) catch {
      // Port 1455 may already be bound (e.g. by Codex CLI); degrade gracefully
      // to manual redirect-URL paste instead of aborting sign-in.
      _ => None
    }
  } else {
    None
  }
  defer (if server is Some(server) { server.close() })
  on_ready(self.authorize_url, server is Some(_))
  let tasks : Array[async () -> LoopbackOutcome] = [
    () => {
      self.cancel_queue.get()
      Cancelled
    },
    () => {
      let code = self.manual_queue.get()
      FromManual(code)
    },
    () => {
      @async.sleep(timeout_ms)
      TimedOut
    },
  ]
  if server is Some(server) {
    tasks.push(() => {
      let (code, conn) = accept_loopback_callback(
        server,
        expected_state=self.state,
      )
      FromBrowser(code, conn)
    })
  }
  let outcome = @async.any(tasks)
  match outcome {
    Cancelled => raise OAuthError("OpenAI sign-in was cancelled")
    TimedOut =>
      raise OAuthError("OpenAI sign-in timed out waiting for the browser")
    FromManual(code) => self.complete_with_code(code)
    FromBrowser(code, conn) => {
      defer conn.close()
      let creds = self.complete_with_code(code)
      respond_loopback_html(conn, 200, "OK", LoginSuccessHtml) catch {
        _ => ()
      }
      creds
    }
  }
}
