// The console uses its own account Bearer for relay operations; the local
// development console needs no credentials. Async's browser
// transport preserves HTTP status codes, including the signed-out 401 signal.

///|
fn console_request(
  path : String,
  method_ : @http.RequestMethod,
  on_done : (Int32, String) -> Unit,
  on_fail : (String) -> Unit,
  token? : String,
) -> Unit {
  @js.Promise::from_async(() => {
    let url = match @browser_chrome.resolve_browser_url(path) {
      Ok((url, _)) => url
      Err(message) => {
        on_fail(message)
        return
      }
    }
    let headers : Map[@http.CaseInsensitiveString, String] = Map([])
    if token is Some(token) {
      headers["Authorization"] = "Bearer " + token
    }
    let (response, body) = @http.request(url, method_, headers, "") catch {
      error => {
        on_fail(error.to_string())
        return
      }
    }
    // Response.text() uses replacement characters for malformed UTF-8.
    on_done(response.code, @utf8.decode_lossy(body.binary(), ignore_bom=true))
  })
  |> ignore
}

///|
/// GET `/v1/auth/me`: 200 is a session, 401 is signed out, anything else
/// is a page-level failure worth a retry button.
fn fetch_console_me(dispatch : @cmd.Emit[Msg]) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    console_request(
      "/v1/auth/me",
      Get,
      (status, body) => {
        scheduler.add(
          dispatch(
            Console(
              match status {
                200 =>
                  match parse_console_me(body) {
                    Some(msg) => msg
                    None => MeFailed(SignInCheckMalformed)
                  }
                401 => MeUnauthorized
                _ => MeFailed(SignInCheckHttp(status))
              },
            ),
          ),
        )
      },
      detail => {
        scheduler.add(dispatch(Console(MeFailed(RelayUnreachable(detail)))))
      },
    )
  })
}

///|
fn parse_console_me(body : String) -> ConsoleMsg? {
  guard (@json.parse(body) catch { _ => return None }) is Object(fields) else {
    return None
  }
  guard @jsonx.json_text(fields, "login") is Some(login) else { return None }
  Some(
    MeLoaded(
      login~,
      avatar=@jsonx.json_text(fields, "avatar_url").unwrap_or(""),
    ),
  )
}

///|
/// GET `/v2/devices` for an account, or the local Dev console's v1 roster.
/// A 401 here means the session expired between
/// requests — fold it into the signed-out state rather than an error.
fn fetch_console_roster(
  dispatch : @cmd.Emit[Msg],
  generation : Int32,
  token? : String,
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    console_request(
      if token is Some(_) {
        "/v2/devices"
      } else {
        "/v1/devices"
      },
      Get,
      token?,
      (status, body) => {
        scheduler.add(
          dispatch(
            Console(
              match status {
                200 =>
                  match parse_console_roster(body) {
                    Some(metas) => RosterLoaded(metas, generation~)
                    None =>
                      RosterFailed(message=DeviceListMalformed, generation~)
                  }
                401 => RosterUnauthorized(generation~, token~)
                _ => RosterFailed(message=DeviceListHttp(status), generation~)
              },
            ),
          ),
        )
      },
      detail => {
        scheduler.add(
          dispatch(
            Console(RosterFailed(message=RelayUnreachable(detail), generation~)),
          ),
        )
      },
    )
  })
}

///|
/// The error line of a failed sign-out: the relay's `{error}` body when it
/// sent one, the HTTP status otherwise.
fn sign_out_error(status : Int32, body : String) -> @account_failure.Failure {
  if (@json.parse(body) catch { _ => null }) is Object(fields) &&
    @jsonx.json_text(fields, "error") is Some(message) {
    return Diagnostic(message)
  }
  RelayHttp(status)
}

///|
/// POST `/v2/auth/logout` for an account; the local Dev console uses v1.
fn sign_out(dispatch : @cmd.Emit[Msg], token? : String) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    console_request(
      if token is Some(_) {
        "/v2/auth/logout"
      } else {
        "/v1/auth/logout"
      },
      Post,
      token?,
      (status, body) => {
        scheduler.add(
          dispatch(
            Console(
              match status {
                200 | 204 | 401 => SignOutDone(token~)
                _ => SignOutFailed(sign_out_error(status, body), token~)
              },
            ),
          ),
        )
      },
      detail => {
        scheduler.add(
          dispatch(Console(SignOutFailed(RelayUnreachable(detail), token~))),
        )
      },
    )
  })
}

///|
fn parse_console_roster(body : String) -> Array[DeviceMeta]? {
  guard (@json.parse(body) catch { _ => return None }) is Object(fields) else {
    return None
  }
  guard fields.get("devices") is Some(Array(items)) else { return None }
  let metas : Array[DeviceMeta] = []
  for item in items {
    guard item is Object(device) else { continue }
    guard @jsonx.json_text(device, "id") is Some(id) else { continue }
    metas.push({
      id,
      name: @jsonx.json_text(device, "name").unwrap_or(id),
      hostname: @jsonx.json_text(device, "hostname"),
      online: device.get("online") is Some(True),
    })
  }
  Some(metas)
}

///|
/// GET the relay's desktop manifest for the app downloads.
fn fetch_downloads(dispatch : @cmd.Emit[Msg]) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    console_request(
      @downloads.ManifestPath,
      Get,
      (status, body) => {
        scheduler.add(dispatch(Downloads(Fetched(status~, body~))))
      },
      _ => scheduler.add(dispatch(Downloads(FetchFailed))),
    )
  })
}

///|
fn revoke_console_device(
  dispatch : @cmd.Emit[Msg],
  id : String,
  token : String,
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    console_request(
      "/v2/devices/" + @uri.encode_component(id),
      Delete,
      token~,
      (status, body) => {
        scheduler.add(
          dispatch(
            Console(
              match status {
                204 | 404 => DeviceRemoved(id~, token~)
                401 => DeviceRemoveUnauthorized(token~)
                _ => DeviceRemoveFailed(sign_out_error(status, body), token~)
              },
            ),
          ),
        )
      },
      detail => {
        scheduler.add(
          dispatch(
            Console(DeviceRemoveFailed(RelayUnreachable(detail), token~)),
          ),
        )
      },
    )
  })
}
