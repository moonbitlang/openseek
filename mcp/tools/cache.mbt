// Per-entry persistent catalog cache under `~/.openseek/mcp-cache/`.
//
// Each cacheable server configuration owns one atomic file named
// `<safe_name>-<sha256>.json`, mirroring `~/.openseek/oauth/`. Separate files
// avoid cross-server lock contention and read-modify-write corruption: writing
// one server never touches another's cache.

///|
const CacheSchemaVersion : Int32 = 1

///|
/// Non-sliding TTL enforced in code (24 hours from live discovery).
const CacheTtlMs : Int64 = 86_400_000L

///|
/// Maximum serialized UTF-8 byte size for a single cache file.
const MaxCacheFileBytes : Int32 = 1_048_576

///|
/// Maximum number of tools admitted into a single cached server snapshot.
const MaxCachedToolsPerServer : Int32 = 512

///|
/// Maximum UTF-16 length of a cached tool name.
const MaxCachedToolNameChars : Int32 = 256

///|
/// Maximum length of the human-readable filename prefix.
const MaxSafeNameChars : Int32 = 32

///|
/// Target upper bound on cache files kept in the cache directory.
const MaxCacheFiles : Int32 = 64

///|
/// Short best-effort deadline for inline atomic cache writes/removals.
const CacheWriteTimeoutMs : Int32 = 1000

///|
/// Shared per-entry disk catalog cache handle (`<dir>/<safe_name>-<hash>.json`).
/// Share one handle across a session's or CLI run's servers so opportunistic
/// directory pruning runs at most once per process.
struct CatalogCache {
  dir : String
  mut pruned : Bool
  allow_loopback : Bool
}

///|
/// Construct a disk catalog cache rooted at `dir`.
pub fn CatalogCache::CatalogCache(dir : String) -> CatalogCache {
  { dir, pruned: false, allow_loopback: false, }
}

///|
/// Resolve the default catalog cache directory (`~/.openseek/mcp-cache`, or
/// `%USERPROFILE%\.openseek\mcp-cache` on Windows), honoring
/// `OPENSEEK_MCP_CACHE_DIR` (`"off"` or `"none"` disables caching).
pub fn default_cache_dir() -> String? {
  if @env.get_env_var("OPENSEEK_MCP_CACHE_DIR") is Some(raw) {
    let trimmed = raw.trim()
    if trimmed.is_empty() ||
      trimmed.equal_ignore_ascii_case("off") ||
      trimmed.equal_ignore_ascii_case("none") {
      return None
    }
    return Some(raw)
  }
  let home = if @async.platform is Windows &&
    @env.get_env_var("USERPROFILE") is Some(home) {
    Some(home)
  } else {
    @env.get_env_var("HOME")
  }
  home.map(dir => "\{dir}/.openseek/mcp-cache")
}

///|
/// Construct the default user-level catalog cache, or `None` when disabled or
/// no home directory is available.
pub fn CatalogCache::default() -> CatalogCache? {
  default_cache_dir().map(dir => CatalogCache(dir))
}

///|
/// Sanitize a server name into a cross-platform ASCII prefix (`[A-Za-z0-9_-]`,
/// at most 32 chars, falling back to `"server"`). The full SHA-256 hash suffix
/// prevents collisions and Windows reserved device names (`CON`, `NUL`, etc.).
fn safe_cache_name(name : String) -> String {
  let buf = StringBuilder()
  let mut count = 0
  let mut prev_dash = true
  for ch in name {
    if count >= MaxSafeNameChars {
      break
    }
    let allowed = (ch >= 'a' && ch <= 'z') ||
      (ch >= 'A' && ch <= 'Z') ||
      (ch >= '0' && ch <= '9') ||
      ch == '_' ||
      ch == '-'
    if allowed {
      buf.write_char(ch)
      count += 1
      prev_dash = ch == '-'
    } else if !prev_dash {
      buf.write_char('-')
      count += 1
      prev_dash = true
    }
  }
  let trimmed = buf.to_string().trim(chars="-").to_owned()
  if trimmed.is_empty() {
    "server"
  } else {
    trimmed
  }
}

///|
/// Whether `filename` matches this cache's managed pattern
/// `^[A-Za-z0-9_-]{1,32}-[0-9a-f]{64}\.json$`.
fn is_managed_cache_filename(filename : String) -> Bool {
  guard filename.strip_suffix(".json") is Some(stem) else { return false }
  // Need at least 1 prefix char + '-' + 64 hex chars.
  let len = stem.length()
  guard len >= 66 && len <= MaxSafeNameChars + 65 else { return false }
  let dash_at = len - 65
  guard stem[dash_at] == '-' else { return false }
  let prefix = stem[:dash_at]
  let hash = stem[dash_at + 1:]
  let prefix_ok = prefix.all(ch => {
    (ch >= 'a' && ch <= 'z') ||
    (ch >= 'A' && ch <= 'Z') ||
    (ch >= '0' && ch <= '9') ||
    ch == '_' ||
    ch == '-'
  })
  let hash_ok = hash.all(ch => {
    (ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f')
  })
  prefix_ok && hash_ok
}

///|
fn parse_ipv4_octet(text : StringView) -> Int32? {
  guard !text.is_empty() &&
    text.length() <= 3 &&
    text.all(ch => ch.is_ascii_digit()) else {
    return None
  }
  try @string.parse_int(text, radix=10) catch {
    _ => None
  } noraise {
    value => if value >= 0 && value <= 255 { Some(value) } else { None }
  }
}

///|
fn is_loopback_ipv4(host : StringView) -> Bool {
  match host.split(".").collect() {
    [a, b, c, d] =>
      parse_ipv4_octet(a) is Some(127) &&
      parse_ipv4_octet(b) is Some(_) &&
      parse_ipv4_octet(c) is Some(_) &&
      parse_ipv4_octet(d) is Some(_)
    _ => false
  }
}

///|
fn is_loopback_ipv6(bracketed : String) -> Bool {
  guard bracketed.strip_prefix("[") is Some(rest) &&
    rest.strip_suffix("]") is Some(inner) else {
    return false
  }
  if inner == "::1" || inner == "0:0:0:0:0:0:0:1" {
    return true
  }
  if inner.strip_prefix("::ffff:") is Some(mapped) {
    return is_loopback_ipv4(mapped)
  }
  false
}

///|
/// Whether an HTTP(S) URL's authority targets a loopback address (`localhost`,
/// `127.0.0.0/8`, or IPv6 loopback). Uses authority parsing rather than
/// substring matching so hosts like `127.example.com` stay cacheable.
fn is_loopback_url(url : String) -> Bool {
  let rest = match url.split_once("://") {
    Some((scheme, after)) if scheme.equal_ignore_ascii_case("http") ||
      scheme.equal_ignore_ascii_case("https") => after
    _ => return false
  }
  let authority = match rest.find_by(ch => ch is ('/' | '?' | '#')) {
    Some(end) => rest[:end]
    None => rest
  }
  let host_port = match authority.rev_split_once("@") {
    Some((_, after)) => after
    None => authority
  }
  if host_port.has_prefix("[") {
    let bracketed = match host_port.find("]") {
      Some(end) => host_port[:end + 1].to_owned().to_lower()
      None => return false
    }
    return is_loopback_ipv6(bracketed)
  }
  let host = match host_port.split_once(":") {
    Some((h, _)) => h.to_owned().to_lower()
    None => host_port.to_owned().to_lower()
  }
  let dns_host = host.trim_end(chars=".").to_owned()
  dns_host == "localhost" || is_loopback_ipv4(dns_host)
}

///|
fn sorted_pairs_json(map : Map[String, String]) -> Json {
  let pairs : Array[(String, String)] = []
  for key, value in map {
    pairs.push((key, value))
  }
  pairs.sort_by((a, b) => a.0.compare(b.0))
  Json::array(pairs.map(pair => Json([Json(pair.0), Json(pair.1)])))
}

///|
fn normalized_headers_json(headers : Map[String, String]) -> Json {
  // Match connect_server's case-insensitive overwrite order before sorting.
  let resolved : Map[String, String] = Map([])
  for name, value in headers {
    resolved[name.to_lower()] = value
  }
  sorted_pairs_json(resolved)
}

///|
fn encode_oauth_identity(oauth : @config.OAuthConfig) -> Json {
  match oauth {
    DeviceCode(cfg) =>
      [
        "device_code",
        cfg.client_id,
        cfg.device_authorization_endpoint,
        cfg.token_endpoint,
        cfg.scopes,
      ]
    AuthorizationCode(cfg) => ["authorization_code", cfg.issuer, cfg.scopes]
  }
}

///|
fn cache_scope_tag(scope : @config.CatalogCache) -> String {
  match scope {
    Off => "off"
    Workspace => "workspace"
    Shared => "shared"
  }
}

///|
/// Resolve the per-entry cache filename for `config`, or `None` when this
/// configuration is not eligible for persistent catalog caching.
fn CatalogCache::entry_filename(
  self : CatalogCache,
  config : @config.McpServer,
  client_name~ : String,
  client_version~ : String,
  workspace_root? : String,
  oauth_generation? : String,
) -> String? {
  let scope = config.catalog_cache()
  guard !(scope is Off) else { return None }
  let scoped_workspace : Json = match scope {
    Workspace =>
      match workspace_root {
        Some(root) if !root.is_empty() => Json(root)
        _ => return None
      }
    Shared => null
    Off => return None
  }
  let transport_identity : Json = match config {
    Stdio(command~, args~, env~, ..) =>
      [
        "stdio",
        Json(command),
        Json::array(args.map(Json::string)),
        sorted_pairs_json(env),
      ]
    Http(url~, headers~, headers_helper~, oauth~, ..) => {
      if !self.allow_loopback && is_loopback_url(url) {
        return None
      }
      let oauth_identity : Json = match oauth {
        Some(cfg) => {
          guard oauth_generation is Some(gen) && !gen.is_empty() else {
            return None
          }
          [encode_oauth_identity(cfg), Json(gen)]
        }
        None => null
      }
      let helper_identity : Json = match headers_helper {
        Some(helper) =>
          [
            Json(helper.command),
            Json::array(helper.arguments.map(Json::string)),
          ]
        None => null
      }
      [
        "http",
        Json(url),
        normalized_headers_json(headers),
        helper_identity,
        oauth_identity,
      ]
    }
  }
  let identity : Json = [
    Json(CacheSchemaVersion),
    Json(client_name),
    Json(client_version),
    Json(config.name()),
    Json(cache_scope_tag(scope)),
    scoped_workspace,
    transport_identity,
  ]
  let hash = @crypto.bytes_to_hex_string(
    @crypto.sha256(@utf8.encode(identity.stringify())),
  )
  Some("\{safe_cache_name(config.name())}-\{hash}.json")
}

///|
fn CatalogCache::entry_path(
  self : CatalogCache,
  config : @config.McpServer,
  client_name~ : String,
  client_version~ : String,
  workspace_root? : String,
  oauth_generation? : String,
) -> String? {
  self
  .entry_filename(
    config,
    client_name~,
    client_version~,
    workspace_root?,
    oauth_generation?,
  )
  .map(filename => "\{self.dir}/\{filename}")
}

///|
/// Open `path` once, enforce the regular-file and UTF-8 byte cap against the
/// same open handle, and decode as JSON. Returns `None` on any miss or error.
async fn read_bounded_json(path : String) -> Json? {
  try {
    let file = @fs.open(path, mode=ReadOnly)
    defer file.close()
    guard file.kind() is Regular else { return None }
    let size = file.size()
    guard size >= 0L && size <= MaxCacheFileBytes.to_int64() else {
      return None
    }
    let buf = @buffer.Buffer()
    for ;; {
      guard file.read() is Some(chunk) else { break }
      guard buf.length() + chunk.length() <= MaxCacheFileBytes else {
        return None
      }
      buf.write_bytesview(chunk)
    }
    let text = @utf8.decode(buf.contents())
    Some(@json.parse(text))
  } catch {
    _ => None
  }
}

///|
fn decode_cached_snapshot(
  json : Json,
  now_ms~ : Int64,
  expected_generation? : String,
) -> CatalogSnapshot? {
  guard json
    is {
      "version": Number(version, ..),
      "observed_at_ms": String(observed_text),
      "tools": Array(raw_tools),
      ..
    } &&
    version == CacheSchemaVersion.to_double() else {
    return None
  }
  let observed_at_ms = @string.parse_int64(observed_text, radix=10) catch {
    _ => return None
  }
  guard observed_at_ms > 0L &&
    observed_at_ms <= now_ms &&
    now_ms - observed_at_ms <= CacheTtlMs else {
    return None
  }
  let stored_generation : String? = match json {
    { "credential_generation": String(gen), .. } if !gen.is_empty() => Some(gen)
    { "credential_generation": Null, .. } => None
    Object(fields) if !fields.contains("credential_generation") => None
    _ => return None
  }
  guard stored_generation == expected_generation else { return None }
  let raw_instructions : String? = match json {
    { "instructions": String(text), .. } => Some(text)
    { "instructions": Null, .. } => None
    Object(fields) if !fields.contains("instructions") => None
    _ => return None
  }
  guard raw_tools.length() <= MaxCachedToolsPerServer else { return None }
  let tools : Array[CatalogTool] = []
  for item in raw_tools {
    guard item
      is {
        "name": String(name),
        "description": String(description),
        "input_schema": input_schema,
        ..
      } &&
      !name.is_empty() &&
      name.length() <= MaxCachedToolNameChars else {
      return None
    }
    let output_schema : Json? = match item {
      { "output_schema": Object(_) as schema, .. } => Some(schema)
      { "output_schema": Null, .. } => None
      Object(fields) if !fields.contains("output_schema") => None
      _ => return None
    }
    tools.push(
      project_tool_fields(name~, description~, input_schema~, output_schema~),
    )
  }
  Some({ instructions: project_instructions(raw_instructions), tools, })
}

///|
fn encode_cached_snapshot(
  snapshot : CatalogSnapshot,
  observed_at_ms~ : Int64,
  oauth_generation? : String,
) -> String? {
  guard snapshot.tools.length() <= MaxCachedToolsPerServer else { return None }
  let encoded_tools : Array[Json] = []
  for tool in snapshot.tools {
    guard !tool.name.is_empty() && tool.name.length() <= MaxCachedToolNameChars else {
      return None
    }
    let record : Map[String, Json] = {
      "name": Json(tool.name),
      "description": Json(tool.description),
      "input_schema": tool.input_schema,
    }
    if tool.output_schema is Some(output) {
      record["output_schema"] = output
    }
    encoded_tools.push(Json::object(record))
  }
  let root : Map[String, Json] = {
    "version": Json(CacheSchemaVersion),
    "observed_at_ms": Json(observed_at_ms.to_string()),
    "tools": Json::array(encoded_tools),
  }
  if oauth_generation is Some(gen) {
    root["credential_generation"] = Json(gen)
  }
  if snapshot.instructions is Some(instructions) {
    root["instructions"] = Json(instructions)
  }
  let text = Json::object(root).stringify()
  guard @utf8.encode(text).length() <= MaxCacheFileBytes else { return None }
  Some(text)
}

///|
/// Read a fresh, valid cached snapshot for `config`, or `None` on miss,
/// expiry, credential mismatch, ineligibility, or error.
async fn CatalogCache::read(
  self : CatalogCache,
  config : @config.McpServer,
  client_name~ : String,
  client_version~ : String,
  workspace_root? : String,
  oauth_generation? : String,
) -> CatalogSnapshot? {
  guard self.entry_path(
      config,
      client_name~,
      client_version~,
      workspace_root?,
      oauth_generation?,
    )
    is Some(path) else {
    return None
  }
  guard read_bounded_json(path) is Some(json) else { return None }
  decode_cached_snapshot(
    json,
    now_ms=@async.now(),
    expected_generation?=oauth_generation,
  )
}

///|
/// Atomically write a bounded snapshot for `config`. Oversized snapshots remove
/// any stale entry instead of silently dropping tools. Best-effort under a
/// short timeout.
async fn CatalogCache::write(
  self : CatalogCache,
  config : @config.McpServer,
  snapshot : CatalogSnapshot,
  observed_at_ms~ : Int64,
  client_name~ : String,
  client_version~ : String,
  workspace_root? : String,
  oauth_generation? : String,
) -> Unit {
  guard self.entry_path(
      config,
      client_name~,
      client_version~,
      workspace_root?,
      oauth_generation?,
    )
    is Some(path) else {
    return
  }
  guard encode_cached_snapshot(snapshot, observed_at_ms~, oauth_generation?)
    is Some(text) else {
    self.remove(
      config,
      client_name~,
      client_version~,
      workspace_root?,
      oauth_generation?,
    )
    return
  }
  ignore(
    @async.with_timeout_opt(CacheWriteTimeoutMs, () => {
      @fs.mkdir(self.dir, permission=0o700, recursive=true, allow_existing=true)
      @atomic_file.write_text_atomic(path, text, permission=0o600)
    }) catch {
      _ => None
    },
  )
}

///|
/// Remove any cached file for `config` (used when a server returns `NoTools`
/// or exceeds admission bounds). Best-effort under a short timeout.
async fn CatalogCache::remove(
  self : CatalogCache,
  config : @config.McpServer,
  client_name~ : String,
  client_version~ : String,
  workspace_root? : String,
  oauth_generation? : String,
) -> Unit {
  guard self.entry_path(
      config,
      client_name~,
      client_version~,
      workspace_root?,
      oauth_generation?,
    )
    is Some(path) else {
    return
  }
  ignore(
    @async.with_timeout_opt(CacheWriteTimeoutMs, () => {
      @fs.remove(path, allow_missing=true)
    }) catch {
      _ => None
    },
  )
}

///|
/// Schedule at most one opportunistic, non-recursive directory prune per cache
/// handle, off the connection completion path. Only regular non-symlink files
/// matching `<safe_name>-<64-hex>.json` are ever considered.
fn CatalogCache::schedule_prune(
  self : CatalogCache,
  group : @async.TaskGroup,
) -> Unit {
  guard !self.pruned else { return }
  self.pruned = true
  group.spawn_bg(no_wait=true, allow_failure=true, () => self.prune())
}

///|
async fn CatalogCache::prune(self : CatalogCache) -> Unit {
  let entries = @fs.readdir(self.dir) catch { _ => return }
  let managed = entries.filter(is_managed_cache_filename)
  guard managed.length() > MaxCacheFiles else { return }
  let now_sec = @async.now() / 1000L
  let expiry_sec = CacheTtlMs / 1000L
  let kept : Array[(String, Int64, Int32)] = []
  for name in managed {
    let path = "\{self.dir}/\{name}"
    let kind = @fs.kind(path, follow_symlink=false) catch { _ => continue }
    guard kind is Regular else { continue }
    let stamp = @fs.mtime(path, follow_symlink=false) catch { _ => continue }
    let sec = stamp.sec()
    let nanos = stamp.subsec_nanos()
    if sec < now_sec - expiry_sec {
      @fs.remove(path, allow_missing=true) catch {
        _ => ()
      }
    } else {
      kept.push((path, sec, nanos))
    }
  }
  guard kept.length() > MaxCacheFiles else { return }
  kept.sort_by((a, b) => (a.1, a.2).compare((b.1, b.2)))
  let excess = kept.length() - MaxCacheFiles
  for i in 0..<excess {
    @fs.remove(kept[i].0, allow_missing=true) catch {
      _ => ()
    }
  }
}
