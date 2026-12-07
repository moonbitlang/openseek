///|
/// One skill source discovered by the host, in ascending precedence order
/// (later sources override earlier ones when two skills declare the same MCP
/// server name). When `stable_id_prefix` is present (for example a canonical
/// plugin key `moonbitlang/typst@mooncakes`), connector IDs use
/// `<stable_id_prefix>#<server>` instead of the physical `mcp.json` path so
/// plugin version upgrades preserve connector IDs across in-flight OAuth flows.
pub(all) struct SkillSource {
  name : String
  path : String
  stable_id_prefix : String?
}

///|
priv struct Entry {
  info : @types.ConnectorInfo
  resource : String
  oauth : @config.OAuthConfig?
}

///|
priv struct Attempt {
  id : String
  pending : Authorization
  entry : Entry
}

///|
/// Owns MCP authorization attempts and their host-local credentials.
struct Service {
  bundled : String?
  overrides : () -> String?
  sources : (async () -> Array[SkillSource])?
  begin_browser : (async (
    @async.TaskGroup,
    String,
    @config.AuthorizationCodeConfig,
    @oauth.CredentialCommit,
  ) -> (String, @async.Task[Unit]))?
  attempts : Map[String, Attempt]
  lock : @async.Mutex
  mut group : @async.TaskGroup?
}

///|
/// Discover connectors in the bundled skills and optional host overrides, or
/// through a host-provided `sources` callback returning skill sources in
/// ascending precedence order.
pub fn Service::Service(
  bundled : String?,
  overrides~ : () -> String? = () => None,
  sources? : async () -> Array[SkillSource],
  begin_browser? : async (
    @async.TaskGroup,
    String,
    @config.AuthorizationCodeConfig,
    @oauth.CredentialCommit,
  ) -> (String, @async.Task[Unit]),
) -> Service {
  {
    bundled,
    overrides,
    sources,
    begin_browser,
    attempts: Map([]),
    lock: Mutex(),
    group: None,
  }
}

///|
/// Tie authorization tasks to the lifetime of the host.
pub fn Service::attach(self : Service, group : @async.TaskGroup) -> Unit {
  self.group = Some(group)
}

///|
/// Whether the host must retain this service for a later poll or cancel.
pub fn Service::has_pending_login(self : Service) -> Bool {
  !self.attempts.is_empty()
}

///|
priv struct Authorization {
  url : String
  code : String?
  credential : @oauth.CredentialCommit
  task : @async.Task[Unit]
}

///|
async fn Authorization::cancel(self : Authorization) -> Unit {
  self.credential.cancel()
  self.task.cancel()
}

///|
fn Attempt::authorization(self : Attempt) -> @types.ConnectorAuthorization {
  { attempt: self.id, url: self.pending.url, code: self.pending.code, }
}

///|
async fn begin_device(
  group : @async.TaskGroup,
  config : @config.DeviceOAuthConfig,
  credential : @oauth.CredentialCommit,
) -> Authorization {
  let device = @oauth.device_auth(config)
  let task = group.spawn(no_wait=true, allow_failure=true, () => {
    credential.save(@oauth.device_access_token(config, device))
  })
  {
    url: device.verification_uri(),
    code: Some(device.user_code()),
    credential,
    task,
  }
}

///|
async fn Service::skill_sources(self : Service) -> Array[SkillSource] {
  if self.sources is Some(discover) {
    return discover()
  }
  let bundled_skills = if self.bundled is Some(path) {
    @agent_skill.discover_skills(path)
  } else {
    []
  }
  let override_skills = if (self.overrides)() is Some(path) {
    @agent_skill.discover_skills(path)
  } else {
    []
  }
  let taken : Set[String] = Set(
    [
      for skill in override_skills => skill.name()
    ],
  )
  let ordered : Array[SkillSource] = []
  for skill in bundled_skills {
    if !taken.contains(skill.name()) {
      ordered.push({
        name: skill.name(),
        path: skill.path(),
        stable_id_prefix: None,
      })
    }
  }
  for skill in override_skills {
    ordered.push({
      name: skill.name(),
      path: skill.path(),
      stable_id_prefix: None,
    })
  }
  ordered
}

///|
async fn Service::entries(self : Service) -> Array[Entry] {
  let library = self.skill_sources()
  let result : Array[Entry] = []
  let server_positions : Map[String, Int32] = Map([])
  fn record_server(name : String, entry : Entry) -> Unit {
    match server_positions.get(name) {
      Some(index) => result[index] = entry
      None => {
        server_positions[name] = result.length()
        result.push(entry)
      }
    }
  }

  for skill in library {
    let skill_path = @path.Path(skill.path)
    guard skill_path.basename() == "SKILL.md" else { continue }
    let dir = skill_path.dirname().to_string()
    let path = skill_path.dirname().join(Path("mcp.json")).to_string()
    let error_id = skill.stable_id_prefix.unwrap_or(path)
    let text = @fs.read_text(path) catch {
      @os_error.OsError(NotFound, ..) => continue
      error => {
        result.push(
          error_entry(
            error_id,
            path,
            skill.name,
            "Cannot read mcp.json: \{error}",
          ),
        )
        continue
      }
    }
    let json = @json.parse(text) catch {
      _ => {
        result.push(error_entry(error_id, path, skill.name, "Invalid mcp.json"))
        continue
      }
    }
    guard json is { "mcpServers": Object(servers), .. } else {
      result.push(
        error_entry(error_id, path, skill.name, "mcpServers must be an object"),
      )
      continue
    }
    for name, server in servers {
      let id = match skill.stable_id_prefix {
        Some(prefix) => "\{prefix}#\{name}"
        None => "\{path}#\{name}"
      }
      let auth = match server {
        { "oauth": _, .. } => "oauth"
        { "headersHelper": _, .. } => "helper"
        _ => "external"
      }
      let info : @types.ConnectorInfo = {
        id,
        name,
        skill: skill.name,
        source: path,
        auth,
        connected: false,
        error: None,
      }
      if auth != "oauth" {
        record_server(name, { info, resource: "", oauth: None, })
        continue
      }
      let env = @env.get_env_vars()
      env["OPENSEEK_SKILL_DIR"] = dir
      let parsed = @config.decode(
        { "mcpServers": Json::object(Map([(name, server)])) },
        env~,
      ) catch {
        error => {
          record_server(name, {
            info: { ..info, auth: "invalid", error: Some("\{error}"), },
            resource: "",
            oauth: None,
          })
          continue
        }
      }
      guard parsed is [Http(url~, oauth=Some(oauth), ..)] else { continue }
      let connected = @oauth.authorized(url, oauth) catch {
        error => {
          record_server(name, {
            info: { ..info, error: Some("Cannot read credentials: \{error}"), },
            resource: url,
            oauth: Some(oauth),
          })
          continue
        }
      }
      record_server(name, {
        info: { ..info, connected, },
        resource: url,
        oauth: Some(oauth),
      })
    }
  }
  result
}

///|
fn error_entry(
  id : String,
  path : String,
  skill : String,
  error : String,
) -> Entry {
  {
    info: {
      id,
      name: skill,
      skill,
      source: path,
      auth: "external",
      connected: false,
      error: Some(error),
    },
    resource: "",
    oauth: None,
  }
}

///|
fn reply(
  entries : Array[Entry],
  authorization? : @types.ConnectorAuthorization,
) -> @types.ConnectorReply {
  { connectors: entries.map(e => e.info), authorization, error: None, }
}

///|
fn failure(error : Error) -> @types.ConnectorReply {
  { connectors: [], authorization: None, error: Some("\{error}"), }
}

///|
pub async fn Service::list(self : Service) -> @types.ConnectorReply {
  reply(self.entries()) catch {
    error => failure(error)
  }
}

///|
async fn Service::cancel_requested_attempt(
  self : Service,
  request : @types.ConnectorRequest,
) -> Unit {
  if self.attempts.get(request.id) is Some(attempt) &&
    request.attempt == Some(attempt.id) {
    attempt.pending.cancel()
    // A commit may have yielded while cancellation waited for it.
    if self.attempts.get(request.id) is Some(current) &&
      current.id == attempt.id {
      self.attempts.remove(request.id)
    }
  }
}

///|
/// Start, observe, or cancel a user-initiated authorization.
pub async fn Service::action(
  self : Service,
  operation : String,
  request : @types.ConnectorRequest,
) -> @types.ConnectorReply {
  if operation == "cancel" {
    self.cancel_requested_attempt(request)
    return self.list()
  }
  if operation == "disconnect" || operation == "connect" {
    if self.attempts.get(request.id) is Some(attempt) {
      attempt.pending.cancel()
    }
  }
  self.lock.acquire()
  defer self.lock.release()
  try {
    if operation == "connect" || operation == "disconnect" {
      // A second request may have published an attempt while this one waited.
      if self.attempts.get(request.id) is Some(attempt) {
        attempt.pending.cancel()
        self.attempts.remove(request.id)
      }
    }
    let entries = self.entries()
    guard entries.iter().find_first(e => e.info.id == request.id) is Some(entry) &&
      entry.oauth is Some(config) else {
      if operation == "poll" {
        self.cancel_requested_attempt(request)
      }
      fail(
        "This connector has no available OAuth configuration; refresh the list",
      )
    }
    match operation {
      "connect" => {
        guard @env.rand(16) is Some(bytes) else {
          fail("Cannot create authorization attempt")
        }
        guard self.group is Some(group) else {
          fail("Authorization requires a running host")
        }
        let credential = @oauth.CredentialCommit(
          config,
          resource=entry.resource,
        )
        let pending = match config {
          DeviceCode(config) => begin_device(group, config, credential)
          AuthorizationCode(config) => {
            guard self.begin_browser is Some(begin_browser) else {
              fail("Browser authorization is unavailable on this host")
            }
            let (url, task) = begin_browser(
              group,
              entry.resource,
              config,
              credential,
            )
            { url, code: None, task, credential, }
          }
        }
        let attempt = { id: @hex.encode(bytes), pending, entry, }
        self.attempts[request.id] = attempt
        reply(entries, authorization=attempt.authorization())
      }
      "poll" => {
        guard self.attempts.get(request.id) is Some(attempt) &&
          request.attempt == Some(attempt.id) else {
          fail("Authorization was cancelled or replaced; connect again")
        }
        guard attempt.entry.oauth == entry.oauth &&
          attempt.entry.resource == entry.resource else {
          self.cancel_requested_attempt(request)
          fail("Connector configuration changed; connect again")
        }
        errdefer self.attempts.remove(request.id)
        if attempt.pending.task.try_wait() is Some(_) {
          self.attempts.remove(request.id)
          reply(self.entries())
        } else {
          reply(entries, authorization=attempt.authorization())
        }
      }
      "disconnect" => {
        @oauth.disconnect(entry.resource, config)
        reply(self.entries())
      }
      _ => fail("Unknown connector operation")
    }
  } catch {
    error => failure(error)
  }
}
