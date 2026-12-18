///|
priv suberror ExportError {
  ExportError(Failure)
  AccountUnauthorized
}

///|
impl Show for ExportError with fn output(self, logger) {
  match self {
    ExportError(failure) => logger.write_string(failure.text(English))
    AccountUnauthorized => logger.write_string("Your account sign-in expired.")
  }
}

///|
/// Capture the account and source once. The owning Host or Cloud service
/// publishes the snapshot; the client sends only source metadata.
fn Model::share(
  self : Model,
  emit : @cmd.Emit[Msg],
  source : Source,
  account : @protocol.AccountSession,
  desktop~ : Bool,
) -> @cmd.Cmd {
  let generation = self.generation
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply : Result[@protocol.SessionShareReply, Failure] = try {
        let crypto : @js.Value = @js.globalThis.get_with_string("crypto")
        let first : String = crypto.apply_with_string(
          "randomUUID",
          ([] : FixedArray[@js.Value]),
        )
        let second : String = crypto.apply_with_string(
          "randomUUID",
          ([] : FixedArray[@js.Value]),
        )
        let idempotency_key = (first + second).replace_all(old="-", new="")
        if source is File(CloudFile(account=owner, ..)) &&
          owner != account.user.user_id {
          raise ExportError(SignInChanged)
        }
        Ok(
          match source {
            Host(channel, payload) => {
              let authorization = share_authorization(
                channel,
                idempotency_key,
                account,
                desktop~,
              )
              @interop.bridge_request(channel, @commands.session_share, {
                generation,
                source: payload,
                idempotency_key,
                authorization,
              })
            }
            File(HostFile(channel, payload)) => {
              let authorization = share_authorization(
                channel,
                idempotency_key,
                account,
                desktop~,
              )
              @interop.bridge_request(channel, @commands.fs_share_file, {
                source: payload,
                idempotency_key,
                authorization,
              })
            }
            Cloud(session~) | File(CloudFile(session~, ..)) => {
              scheduler.add(
                emit(Progress({ generation, progress: Waiting(attempt=1), })),
              )
              let url = @cloud.share(
                account.token,
                session,
                idempotency_key,
                path?=match source {
                  File(CloudFile(path~, ..)) => Some(path)
                  _ => None
                },
                scope=match source {
                  File(CloudFile(scope~, ..)) => scope
                  _ => Workspace
                },
              ) catch {
                @cloud.RequestError::RequestError(@cloud.Failure::Unauthorized) =>
                  raise AccountUnauthorized
                @cloud.RequestError::RequestError(error) =>
                  raise ExportError(Cloud(error))
                _ => raise ExportError(Cloud(@cloud.Failure::Unreachable))
              }
              @protocol.Shared(url~)
            }
          },
        )
      } catch {
        AccountUnauthorized => Ok(@protocol.SignInRequired)
        ExportError(failure) => Err(failure)
        error => Err(Bridge(@interop.bridge_problem(error)))
      }
      scheduler.add(emit(Published(generation~, reply)))
    })
    |> ignore
  })
}

///|
/// Browsers use their own API origin; Proton uses the fixed account issuer.
async fn upload_grant(
  device : String,
  idempotency_key : String,
  token : String,
  desktop~ : Bool,
) -> @protocol.ShareAuthorization {
  let base : String = if desktop {
    "https://moonbit365.com/"
  } else {
    @js.Value::cast_from(@dom.document()).get_with_string("baseURI")
  }
  let url = match @base_browser.resolve_url("/v2/shares/upload-grants", base~) {
    Ok((url, _)) => url
    Err(message) => raise ExportError(Diagnostic(message))
  }
  let body : Json = { "device_id": device, "idempotency_key": idempotency_key }
  let (response, result) = @http.post(url, body.stringify(), headers={
    "Authorization": "Bearer \{token}",
    "Content-Type": "application/json",
  })
  if response.code == 401 {
    raise AccountUnauthorized
  }
  guard response.code == 201 else {
    raise ExportError(ShareAuthorizationHttp(response.code))
  }
  let json = result.json() catch {
    _ => raise ExportError(InvalidUploadPermission)
  }
  guard json
    is {
      "upload_token": String(upload_token),
      "expires_in": Number(expires_in, ..),
      ..
    } &&
    upload_token.has_prefix("sug_") &&
    expires_in > 0 &&
    expires_in == expires_in.to_int().to_double() else {
    raise ExportError(InvalidUploadPermission)
  }
  @protocol.UploadGrant(upload_token~)
}

///|
async fn capture(
  source : Source,
  account : @protocol.AccountSession?,
) -> @protocol.SessionSnapshot {
  match source {
    Host(channel, payload) =>
      @interop.bridge_request(channel, @commands.session_snapshot, payload)
    File(_) => raise ExportError(DownloadFromFilePanel)
    Cloud(session~) => {
      guard account is Some(account) else { raise ExportError(SignInToExport) }
      @cloud.export_snapshot(account.token, session) catch {
        @cloud.RequestError::RequestError(@cloud.Failure::Unauthorized) =>
          raise AccountUnauthorized
        @cloud.RequestError::RequestError(error) =>
          raise ExportError(Cloud(error))
        _ => raise ExportError(Cloud(@cloud.Failure::Unreachable))
      }
    }
  }
}

///|
/// Each dialog owns at most one download. Reserve its generation before the
/// async capture so closing it also prevents a late handoff to the picker.
priv struct PendingSave {
  generation : Int32
  mut request_id : String?
  emit : (Msg) -> Unit
}

///|
let pending_saves : Map[String, PendingSave] = Map([])

///|
fn Model::begin_save(self : Model, emit : (Msg) -> Unit) -> Unit {
  pending_saves[self.id_prefix] = {
    generation: self.generation,
    request_id: None,
    emit,
  }
}

///|
fn Model::retire_save(self : Model) -> Unit {
  if pending_saves.get(self.id_prefix) is Some(save) &&
    save.generation == self.generation {
    pending_saves.remove(self.id_prefix)
  }
}

///|
fn Model::register_save(self : Model) -> String? {
  guard pending_saves.get(self.id_prefix) is Some(save) &&
    save.generation == self.generation else {
    return None
  }
  let request_id = @uuid.mint()
  save.request_id = Some(request_id)
  ignore(@mobile_shell.export_save.bind(complete_save))
  Some(request_id)
}

///|
fn complete_save(
  command : @mobile_shell.ExportSaveCommand,
  done : (@mobile_shell.Outcome) -> Unit,
) -> Bool {
  guard pending_saves
    .iter()
    .find_first(entry => entry.1.request_id == Some(command.request_id))
    is Some((owner, save)) else {
    return false
  }
  pending_saves.remove(owner)
  let result : DownloadResult = match command.outcome {
    Saved(display_name~) => Saved(path=display_name, opened=false)
    Cancelled => Cancelled
    Failed(reason~) => Failed(Diagnostic(reason))
  }
  (save.emit)(Downloaded(generation=save.generation, result))
  done(Completed)
  true
}

///|
fn DownloadResult::from_reply(
  reply : @protocol.SessionExportReply,
) -> DownloadResult {
  match reply.path {
    None => Cancelled
    Some(_) => Saved(path=reply.path, opened=reply.opened)
  }
}

///|
fn download_blob(anchor : @dom.Element, html : String) -> Unit {
  let blob = @dom.Blob::from_bytes(
    @utf8.encode(html),
    "text/html;charset=utf-8",
  )
  let urls : @js.Value = @js.globalThis.get_with_string("URL")
  let url : String = urls.apply_with_string("createObjectURL", [
    @js.Value::cast_from(blob),
  ])
  anchor.set_attribute("href", url)
  anchor.set_attribute("download", "conversation.html")
  if anchor.to_html_element() is Some(element) {
    element.click()
  }
  @base_browser.schedule_timeout(
    () => {
      let _ : Unit = urls.apply_with_string("revokeObjectURL", [
        @js.Value::cast_from(url),
      ])
    },
    1000,
  )
  |> ignore
}

///|
fn Model::download(
  self : Model,
  emit : @cmd.Emit[Msg],
  source : Source,
  account : @protocol.AccountSession?,
  desktop~ : Bool,
) -> @cmd.Cmd {
  let generation = self.generation
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let wait_for_save = !desktop && @mobile_shell.owns(ExportSave)
      if wait_for_save {
        self.begin_save(msg => scheduler.add(emit(msg)))
      }
      let result : DownloadResult = try {
        if desktop && source is Host(Local, payload) {
          DownloadResult::from_reply(
            @interop.bridge_request(Local, @commands.session_export, payload),
          )
        } else {
          let files = capture(source, account)
          if desktop {
            DownloadResult::from_reply(
              @interop.bridge_request(Local, @commands.session_snapshot_save, {
                session: match source {
                  Host(_, payload) => payload.session
                  Cloud(session~) => session
                  File(_) => raise ExportError(DownloadFromFilePanel)
                },
                html: files.html,
              }),
            )
          } else {
            let anchor = @dom.document().create_element("a")
            if wait_for_save {
              guard @mobile_shell.current_document_id() is Some(doc_id) else {
                raise ExportError(
                  Diagnostic("The export document is no longer active."),
                )
              }
              guard self.register_save() is Some(request_id) else { return }
              anchor.set_attribute("data-export-request-id", request_id)
              anchor.set_attribute("data-export-document-id", doc_id)
            }
            download_blob(anchor, files.html)
            if wait_for_save {
              return
            }
            Saved(path=Some("conversation.html"), opened=false)
          }
        }
      } catch {
        AccountUnauthorized => {
          scheduler.add(
            emit(Published(generation~, Ok(@protocol.SignInRequired))),
          )
          Failed(AccountSignInExpired)
        }
        ExportError(failure) => Failed(failure)
        error => Failed(Bridge(@interop.bridge_problem(error)))
      }
      if wait_for_save {
        self.retire_save()
      }
      scheduler.add(emit(Downloaded(generation~, result)))
    })
    |> ignore
  })
}

///|
/// Only native sign-in can be cancelled through this window's bridge.
fn cancel_sign_in() -> @cmd.Cmd {
  @cmd.custom_cmd(_ => {
    @js.Promise::from_async(() => {
      let _ = @interop.bridge_request(
        Local,
        @commands.auth_cancel,
        @protocol.NoPayload,
      ) catch {
        _ => return
      }
    })
    |> ignore
  })
}

///|
async fn share_authorization(
  channel : @interop.ChannelId,
  key : String,
  account : @protocol.AccountSession,
  desktop~ : Bool,
) -> @protocol.ShareAuthorization {
  match channel {
    Local => LocalAccount(user_id=account.user.user_id)
    Remote(device) => upload_grant(device, key, account.token, desktop~)
  }
}
