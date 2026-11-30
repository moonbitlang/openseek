// auth.json: the account credential and optional device permission, with
// their issuer and the identity labels the Settings page shows
// without a network round-trip. Lives in the host runtime dir next to
// engine-settings.json, same atomicity and permission rules (an atomic 0600
// save; the file holds a credential).

///|
const AuthFileVersion = 2

///|
const AuthFileName = "auth.json"

///|
fn auth_file(runtime_dir : @pathx.Path) -> @pathx.Path {
  runtime_dir.join(AuthFileName)
}

///|
fn session_to_json(session : AuthSession) -> Json {
  let fields : Map[String, Json] = {
    "version": Json(AuthFileVersion),
    "server_url": Json(session.server_url),
    "account": session.account.to_json(),
  }
  if session.device is Some(device) {
    fields["device"] = {
      "token": device.token,
      "id": device.id,
      "name": device.name,
    }
  }
  Json(fields)
}

///|
/// Account origins before `AccountOrigin`. They still serve the same API
/// process, so a sign-in saved against either is the same account and device.
const PreviousAccountOrigin = "https://seekmoon.moonbitlang.com"

///|
const LegacyAccountOrigin = "https://openseek-api.moonbitlang.cn"

///|
/// Version one held a device credential, never an account. Require explicit
/// account sign-in instead of guessing which old Cloud/device identity wins.
/// A sign-in saved against `PreviousAccountOrigin` or `LegacyAccountOrigin`
/// loads as `AccountOrigin`'s.
fn session_from_json(json : Json) -> AuthSession? {
  guard json
    is {
      "version": 2,
      "server_url": String(server_url),
      "account": account,
      ..
    } &&
    (
      server_url == AccountOrigin ||
      server_url == PreviousAccountOrigin ||
      server_url == LegacyAccountOrigin
    ) else {
    return None
  }
  let server_url = AccountOrigin
  let account : @protocol.AccountSession = @json.from_json(account) catch {
    _ => return None
  }
  let device = match json {
    {
      "device": {
        "token": String(token),
        "id": String(id),
        "name": String(name),
        ..
      },
      ..
    } => {
      if !token.has_prefix("odt_") || id.is_blank() {
        return None
      }
      Some(DeviceRegistration::{ token, id, name, })
    }
    Object(fields) if fields.contains("device") => return None
    _ => None
  }
  Some({ server_url, account, device, })
}

///|
/// Read the persisted session; absence and corruption both read as signed
/// out.
async fn load_session_file(runtime_dir : @pathx.Path) -> AuthSession? {
  guard (@fsx.try_read_text(auth_file(runtime_dir)) catch { _ => None })
    is Some(text) else {
    return None
  }
  let json = @json.parse(text) catch { _ => return None }
  session_from_json(json)
}

///|
/// Atomic 0600 save, like the engine settings store.
async fn save_session_file(
  runtime_dir : @pathx.Path,
  session : AuthSession,
) -> Unit {
  let text = session_to_json(session).stringify(indent=2)
  @openseek/atomic_file.write_text_atomic(
    auth_file(runtime_dir).to_string(),
    text,
    permission=0o600,
  ) catch {
    error => raise AuthError("could not save the sign-in file: \{error}")
  }
}

///|
/// Make sign-out durable before best-effort removal. Truncating the
/// credential to `{}` first means a crash or an unlink failure can leave a
/// file behind, but `load_session_file` will read that marker as signed out
/// instead of restoring the old account credential.
async fn delete_session_file(runtime_dir : @pathx.Path) -> Unit {
  let target = auth_file(runtime_dir)
  @fs.write_text(
    target.to_string(),
    "{}",
    create_mode=CreateOrTruncate,
    permission=0o600,
  ) catch {
    error => raise AuthError("could not clear the sign-in file: \{error}")
  }
  @fsx.remove_if_exists(target) catch {
    error =>
      if @xlog.warn(category="auth") is Some(event) {
        event
        ..write_object_begin()
        ..write_object_field(
          "message", "could not remove the cleared sign-in marker",
        )
        ..write_object_field("error", "\{error}")
        .write_object_end()
      }
  }
}
