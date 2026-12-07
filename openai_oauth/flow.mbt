///|
const LoginTimeoutMs : Int32 = 300_000

///|
const LoopbackReadTimeoutMs : Int32 = 5_000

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
const MaxLoopbackConcurrency : Int32 = 8

///|
async fn handle_loopback_connection(
  conn : @http.ServerConnection,
  expected_state~ : String,
) -> CallbackParse {
  let parsed_opt = @async.with_timeout_opt(LoopbackReadTimeoutMs, () => {
    let req = conn.read_request()
    let host_ok = match req.headers.get("host") {
      Some(host) => is_loopback_host(host)
      None => true
    }
    let parsed = if !(req.meth is Get) || !host_ok {
      Invalid("unsupported request")
    } else {
      parse_callback_target(req.path, expected_state~)
    }
    match parsed {
      Granted(_) => ()
      Denied(_) => respond_loopback_html(conn, 200, "OK", LoginDeniedHtml)
      Invalid(_) => respond_loopback_html(conn, 404, "Not Found", "not found")
    }
    parsed
  })
  match parsed_opt {
    Some(parsed) => parsed
    None => Invalid("timed out")
  }
}

///|
async fn accept_loopback_callback(
  server : @http.Server,
  expected_state~ : String,
) -> (String, @http.ServerConnection) {
  let slots = @async.Semaphore(MaxLoopbackConcurrency)
  let open_conns : Map[Int32, @http.ServerConnection] = Map([])
  let mut next_conn_id = 0
  let mut result : Result[(String, @http.ServerConnection), String]? = None
  let mut result_handed_off = false
  defer (for _, conn in open_conns {
    conn.close()
  })
  defer (if !result_handed_off && result is Some(Ok((_, conn))) {
    conn.close()
  })
  @async.with_task_group(group => {
    for ;; {
      slots.acquire()
      let conn = {
        errdefer slots.release()
        server.accept()
      }
      let conn_id = next_conn_id
      next_conn_id += 1
      open_conns[conn_id] = conn
      group.spawn_bg(no_wait=true, allow_failure=true, () => {
        defer slots.release()
        defer (if open_conns.get(conn_id) is Some(c) {
          open_conns.remove(conn_id)
          c.close()
        })
        let outcome = handle_loopback_connection(conn, expected_state~) catch {
          _ => return
        }
        match outcome {
          Granted(code) =>
            if result is None {
              open_conns.remove(conn_id)
              result = Some(Ok((code, conn)))
              group.return_immediately()
            }
          Denied(reason) =>
            if result is None {
              result = Some(Err(reason))
              group.return_immediately()
            }
          Invalid(_) => ()
        }
      })
    }
  })
  match result {
    Some(Ok(granted)) => {
      result_handed_off = true
      granted
    }
    Some(Err(reason)) =>
      raise OAuthError("OpenAI sign-in was declined: \{reason}")
    None => raise OAuthError("OpenAI sign-in was cancelled")
  }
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
/// loopback server. Useful for headless/CLI flows that already read the pasted
/// callback input directly.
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
async fn bind_loopback_servers(port : Int32) -> Array[@http.Server] {
  let addr4 = @socket.Addr::parse("127.0.0.1:\{port}") catch {
    _ => raise OAuthError("invalid callback port \{port}")
  }
  guard (Some(@http.Server(addr4, reuse_addr=true)) catch { _ => None })
    is Some(server4) else {
    return []
  }
  let mut handed_off = false
  defer (if !handed_off { server4.close() })
  let servers : Array[@http.Server] = [server4]
  if (Some(@socket.Addr::parse("[::1]:\{port}")) catch { _ => None })
    is Some(addr6) {
    match (Some(@http.Server(addr6, reuse_addr=true)) catch { _ => None }) {
      Some(server6) => servers.push(server6)
      None => {
        // Distinguish IPv6 unavailable from port already in use on IPv6:
        // if an ephemeral `[::1]:0` bind succeeds, the target port is occupied
        // on IPv6 and `localhost` redirects may hit another process.
        let ipv6_available = match
          (Some(@socket.Addr::parse("[::1]:0")) catch { _ => None }) {
          Some(probe_addr) =>
            match (Some(@http.Server(probe_addr)) catch { _ => None }) {
              Some(probe) => {
                probe.close()
                true
              }
              None => false
            }
          None => false
        }
        if ipv6_available {
          return []
        }
      }
    }
  }
  handed_off = true
  servers
}

///|
/// Bind the loopback callback server (if `bind_loopback=true`), invoke
/// `on_ready(authorize_url, listening)`, and wait until either the browser
/// redirects to `localhost:<callback_port>/auth/callback`, `submit_manual` is
/// called, `cancel` is triggered, or `timeout_ms` expires.
pub async fn LoginSession::wait_and_complete(
  self : LoginSession,
  bind_loopback~ : Bool = true,
  timeout_ms~ : Int32 = LoginTimeoutMs,
  on_ready~ : (String, Bool) -> Unit = (_, _) => (),
) -> Credentials {
  let servers : Array[@http.Server] = if bind_loopback {
    bind_loopback_servers(self.config.callback_port)
  } else {
    []
  }
  defer (for server in servers {
    server.close()
  })
  on_ready(self.authorize_url, !servers.is_empty())
  let mut winner : LoopbackOutcome? = None
  let mut winner_handed_off = false
  let mut loopback_error : Error? = None
  defer (if !winner_handed_off && winner is Some(FromBrowser(_, conn)) {
    conn.close()
  })
  @async.with_task_group(group => {
    async fn settle(outcome : LoopbackOutcome) -> Unit {
      if winner is None && loopback_error is None {
        winner = Some(outcome)
        group.return_immediately()
      } else if outcome is FromBrowser(_, conn) {
        conn.close()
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
      settle(FromManual(code))
    })
    group.spawn_bg(allow_failure=true, () => {
      @async.sleep(timeout_ms)
      settle(TimedOut)
    })
    for server in servers {
      let listener = server
      group.spawn_bg(allow_failure=true, () => {
        try {
          let (code, conn) = accept_loopback_callback(
            listener,
            expected_state=self.state,
          )
          settle(FromBrowser(code, conn))
        } catch {
          err =>
            if winner is None && loopback_error is None {
              loopback_error = Some(err)
              group.return_immediately()
            }
        }
      })
    }
  })
  if loopback_error is Some(err) {
    raise err
  }
  match winner {
    Some(Cancelled) | None => raise OAuthError("OpenAI sign-in was cancelled")
    Some(TimedOut) =>
      raise OAuthError("OpenAI sign-in timed out waiting for the browser")
    Some(FromManual(code)) => self.complete_with_code(code)
    Some(FromBrowser(code, conn)) => {
      winner_handed_off = true
      defer conn.close()
      let creds = self.complete_with_code(code)
      respond_loopback_html(conn, 200, "OK", LoginSuccessHtml) catch {
        _ => ()
      }
      creds
    }
  }
}
