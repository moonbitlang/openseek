///|
/// Refresh window before token expiration (60 seconds).
const RefreshMarginMs : Int64 = 60_000L

///|
/// Resolve the default OpenAI OAuth credential file path.
/// Honors `OPENSEEK_OPENAI_OAUTH_FILE` when set and non-blank; otherwise falls
/// back to `~/.openseek/openai-oauth.json`.
pub fn default_store_path() -> String raise OAuthError {
  if @env.get_env_var(StoreFileEnv) is Some(path) && !path.is_blank() {
    return path.trim().to_owned()
  }
  let home = if @async.platform is Windows &&
    @env.get_env_var("USERPROFILE") is Some(home) &&
    !home.is_blank() {
    Some(home)
  } else {
    @env.get_env_var("HOME").filter(home => !home.is_blank())
  }
  guard home is Some(home) else {
    raise OAuthError("cannot locate home directory for OpenAI OAuth storage")
  }
  @path.Path(home).join(".openseek").join("openai-oauth.json").to_string()
}

///|
fn encode_credentials(creds : Credentials) -> Json {
  let fields : Map[String, Json] = {
    "version": Json(1),
    "access_token": Json(creds.access_token),
    "refresh_token": Json(creds.refresh_token),
    "expires_at_ms": Json(creds.expires_at_ms.to_double()),
    "account_id": Json(creds.account_id),
  }
  if creds.email is Some(email) {
    fields["email"] = Json(email)
  }
  if creds.plan_type is Some(plan_type) {
    fields["plan_type"] = Json(plan_type)
  }
  Json::object(fields)
}

///|
fn decode_credentials(json : Json) -> Credentials raise OAuthError {
  guard json
    is {
      "access_token": String(access_token),
      "refresh_token": String(refresh_token),
      "expires_at_ms": Number(expires_at, ..),
      "account_id": String(account_id),
      ..
    } &&
    !access_token.is_blank() &&
    !refresh_token.is_blank() &&
    !account_id.is_blank() else {
    raise OAuthError("invalid OpenAI OAuth credential file")
  }
  let email = match json {
    { "email": String(v), .. } if !v.is_blank() => Some(v)
    _ => None
  }
  let plan_type = match json {
    { "plan_type": String(v), .. } if !v.is_blank() => Some(v)
    _ => None
  }
  {
    access_token,
    refresh_token,
    expires_at_ms: expires_at.to_int64(),
    account_id,
    email,
    plan_type,
  }
}

///|
async fn ensure_parent_dir(path : String) -> Unit {
  let parent = @path.Path(path).dirname().to_string()
  if !parent.is_empty() && parent != "." {
    @fs.mkdir(parent, permission=0o700, recursive=true, allow_existing=true) catch {
      error =>
        raise OAuthError(
          "cannot create OpenAI OAuth directory \{parent}: \{error}",
        )
    }
  }
}

///|
let store_mutex : @async.Mutex = Mutex()

///|
priv struct StoreLock {
  file : @fs.File
}

///|
fn StoreLock::release(self : StoreLock) -> Unit {
  self.file.unlock()
  self.file.close()
  store_mutex.release()
}

///|
async fn lock_store(path : String) -> StoreLock {
  store_mutex.acquire()
  errdefer store_mutex.release()
  ensure_parent_dir(path)
  let file = @fs.open(
    path + ".lock",
    mode=ReadWrite,
    create_mode=OpenOrCreate,
    permission=0o600,
  ) catch {
    error => raise OAuthError("cannot open OpenAI OAuth lock file: \{error}")
  }
  errdefer file.close()
  file.lock(Exclusive) catch {
    error => raise OAuthError("cannot lock OpenAI OAuth store: \{error}")
  }
  { file, }
}

///|
async fn read_credentials_unlocked(path : String) -> Credentials? {
  let text = @fs.read_text(path) catch {
    @os_error.OsError(NotFound, ..) => return None
    error => raise OAuthError("cannot read OpenAI OAuth store: \{error}")
  }
  let json = @json.parse(text) catch {
    _ => raise OAuthError("corrupted OpenAI OAuth credential file")
  }
  Some(decode_credentials(json))
}

///|
async fn write_credentials_unlocked(path : String, creds : Credentials) -> Unit {
  let previous_account = match
    (read_credentials_unlocked(path) catch { _ => None }) {
    Some(prev) => Some(prev.account_id)
    None => None
  }
  ensure_parent_dir(path)
  let encoded = encode_credentials(creds).stringify(indent=2)
  @atomic_file.write_atomic(
    path,
    file => {
      file.text.write(encoded)
      file.sync()
    },
    replace=true,
    permission=0o600,
  ) catch {
    error => raise OAuthError("cannot save OpenAI OAuth credentials: \{error}")
  }
  if previous_account is Some(prev_id) && prev_id != creds.account_id {
    @fs.remove(models_cache_path(path), allow_missing=true) catch {
      _ => ()
    }
  }
}

///|
/// Load stored OpenAI OAuth credentials from `path`, returning `None` if absent.
pub async fn load_credentials(path~ : String) -> Credentials? {
  read_credentials_unlocked(path)
}

///|
/// Return non-secret account status for `path` without touching the network.
pub async fn status(path~ : String) -> AccountStatus {
  match load_credentials(path~) {
    Some(creds) => creds.status()
    None => AccountStatus::signed_out()
  }
}

///|
/// Persist OpenAI OAuth credentials atomically with 0600 permissions under the
/// cross-process store lock.
pub async fn save_credentials(path~ : String, creds : Credentials) -> Unit {
  let lock = lock_store(path)
  defer lock.release()
  write_credentials_unlocked(path, creds)
}

///|
async fn save_credentials_unless_cancelled(
  path~ : String,
  creds : Credentials,
  is_cancelled : () -> Bool,
) -> Unit {
  let lock = lock_store(path)
  defer lock.release()
  if is_cancelled() {
    raise OAuthError("OpenAI sign-in was cancelled")
  }
  write_credentials_unlocked(path, creds)
}

///|
/// Remove stored OpenAI OAuth credentials and cached model catalog under the
/// cross-process store lock.
pub async fn clear_credentials(path~ : String) -> Unit {
  let lock = lock_store(path)
  defer lock.release()
  @fs.remove(path, allow_missing=true) catch {
    error =>
      raise OAuthError("cannot remove OpenAI OAuth credentials: \{error}")
  }
  @fs.remove(models_cache_path(path), allow_missing=true) catch {
    error =>
      raise OAuthError("cannot remove OpenAI OAuth models cache: \{error}")
  }
}

///|
fn Credentials::needs_refresh(self : Credentials, now_ms : Int64) -> Bool {
  now_ms + RefreshMarginMs >= self.expires_at_ms
}

///|
/// Read usable OpenAI OAuth credentials from `path`, refreshing them under an
/// exclusive cross-process file lock if expired, within 60s of expiry, or when
/// `force_refresh=true` (e.g. after HTTP 401).
pub async fn resolve_valid_credentials(
  path~ : String,
  config~ : Config = Config::default(),
  force_refresh~ : Bool = false,
  failed_access_token? : String,
) -> Credentials {
  let now_ms = @env.now().reinterpret_as_int64()
  let initial = match read_credentials_unlocked(path) {
    Some(creds) => creds
    None =>
      raise OAuthError(
        "not signed in to OpenAI; sign in via Settings or `openseek auth login openai`",
      )
  }
  if !force_refresh && !initial.needs_refresh(now_ms) {
    return initial
  }
  let lock = lock_store(path)
  defer lock.release()
  // Re-read after taking the lock: another process may have already rotated
  // the refresh token while we waited.
  let current = match read_credentials_unlocked(path) {
    Some(creds) => creds
    None =>
      raise OAuthError(
        "not signed in to OpenAI; sign in via Settings or `openseek auth login openai`",
      )
  }
  let now_locked = @env.now().reinterpret_as_int64()
  let already_rotated = match failed_access_token {
    Some(failed) => current.access_token != failed
    None => current.access_token != initial.access_token
  }
  if !current.needs_refresh(now_locked) && (!force_refresh || already_rotated) {
    return current
  }
  // Run `refresh_tokens` in a child task so its HTTP timeout remains effective,
  // while shielding the wait + atomic save so a rotated refresh token is never
  // lost if the outer caller is cancelled mid-flight.
  let refreshed : Ref[Credentials?] = Ref(None)
  @async.protect_from_cancel(() => {
    @async.with_task_group(group => {
      let task = group.spawn(() => {
        refresh_tokens(
          config~,
          refresh_token=current.refresh_token,
          fallback_account_id=current.account_id,
          fallback_email?=current.email,
          fallback_plan_type?=current.plan_type,
        )
      })
      let fresh = task.wait()
      write_credentials_unlocked(path, fresh)
      refreshed.val = Some(fresh)
    })
  })
  match refreshed.val {
    Some(fresh) => fresh
    None => raise OAuthError("OpenAI token refresh returned no credentials")
  }
}
