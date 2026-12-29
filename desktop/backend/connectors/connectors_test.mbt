///|
async test "settings discovers bundled skills user overrides and reports malformed MCP" {
  let dir = @fs.tmpdir(prefix="seekmoon-connectors-")
  defer @fs.remove(dir, recursive=true)
  let old_library = @env.get_env_var("OPENSEEK_GLOBAL_SKILLS_DIR")
  let old_tokens = @env.get_env_var("OPENSEEK_OAUTH_DIR")
  defer {
    if old_library is Some(value) {
      @env.set_env_var("OPENSEEK_GLOBAL_SKILLS_DIR", value)
    } else {
      @env.unset_env_var("OPENSEEK_GLOBAL_SKILLS_DIR")
    }
    if old_tokens is Some(value) {
      @env.set_env_var("OPENSEEK_OAUTH_DIR", value)
    } else {
      @env.unset_env_var("OPENSEEK_OAUTH_DIR")
    }
  }
  @env.set_env_var("OPENSEEK_GLOBAL_SKILLS_DIR", "\{dir}/user")
  @env.set_env_var("OPENSEEK_OAUTH_DIR", "\{dir}/tokens")
  for library in ["bundled", "user"] {
    @fs.mkdir("\{dir}/\{library}/github", recursive=true)
    @fs.write_text(
      "\{dir}/\{library}/github/SKILL.md",
      "---\nname: github\ndescription: GitHub tools\n---\nUse GitHub MCP.\n",
    )
  }
  @fs.write_text("\{dir}/bundled/github/mcp.json", "invalid")
  @fs.write_text(
    "\{dir}/user/github/mcp.json",
    "{\"mcpServers\":{\"github\":{\"url\":\"https://example.com/mcp\",\"oauth\":{\"grantType\":\"device_code\",\"clientId\":\"test\",\"deviceAuthorizationEndpoint\":\"https://example.com/device\",\"tokenEndpoint\":\"https://example.com/token\"}}}}",
  )
  let service = @connectors.create(Some(@pathx.Path("\{dir}/bundled")))
  let listed = service.list()
  assert_eq(listed.error, None)
  assert_eq(listed.connectors.length(), 1)
  let row = listed.connectors[0]
  assert_eq(row.source, "\{dir}/user/github/mcp.json")
  assert_eq(row.auth, "oauth")
  assert_false(row.connected)
  assert_eq(row.error, None)
  // A different resource named github must not supply its token to github.com.
  let resource = "https://api.githubcopilot.com/mcp/"
  assert_true(service.device_config("github", resource~) is None)
  let configs = @config.decode(
    @json.parse(@fs.read_text("\{dir}/user/github/mcp.json")),
  )
  guard configs is [Http(url~, oauth=Some(oauth), ..)] else {
    fail("missing fixture OAuth")
  }
  @fs.mkdir("\{dir}/tokens")
  @fs.write_text("\{dir}/tokens/\{@oauth.key(url, oauth)}.json", "malformed")
  let broken = service.list()
  assert_eq(broken.connectors[0].auth, "oauth")
  assert_true(broken.connectors[0].error is Some(_))
  let removed = service.action("disconnect", { id: row.id, attempt: None, })
  assert_eq(removed.error, None)
  assert_eq(removed.connectors[0].error, None)
  assert_false(removed.connectors[0].connected)
  let stale = service.action("poll", { id: row.id, attempt: Some("stale"), })
  assert_true(stale.error is Some(_))
  // Cancel remains idempotent even after a skill has been removed.
  @fs.remove("\{dir}/user/github/mcp.json")
  let cancelled = service.action("cancel", {
    id: row.id,
    attempt: Some("stale"),
  })
  assert_eq(cancelled.error, None)
  assert_eq(cancelled.connectors.length(), 0)
  @fs.write_text(
    "\{dir}/user/github/mcp.json",
    "{\"mcpServers\":{\"github\":{\"url\":\"https://example.com/mcp\",\"oauth\":{}}}}",
  )
  let invalid_config = service.list()
  assert_eq(invalid_config.connectors[0].auth, "invalid")
  assert_true(invalid_config.connectors[0].error is Some(_))
  @fs.write_text("\{dir}/user/github/mcp.json", "malformed")
  let invalid = service.list()
  assert_eq(invalid.error, None)
  assert_true(invalid.connectors[0].error is Some(_))
  let github_config =
    #|{"mcpServers":{"github":{"url":"https://api.githubcopilot.com/mcp/","oauth":{
    #|  "grantType":"device_code","clientId":"fixture",
    #|  "deviceAuthorizationEndpoint":"https://github.com/login/device/code",
    #|  "tokenEndpoint":"https://github.com/login/oauth/access_token"
    #|}}}}
  @fs.write_text("\{dir}/user/github/mcp.json", github_config)
  let auth = @connectors.github_auth(service)
  assert_eq(auth.connector_id, row.id)
  assert_eq(auth.client_id, "fixture")
  assert_eq(auth.token, None)
  let (_, device) = service.device_config("github", resource~).unwrap()
  @fs.write_text(
    "\{dir}/tokens/\{@oauth.key(resource, DeviceCode(device))}.json",
    "{\"access_token\":\"from-settings\",\"expires_at\":null}",
  )
  assert_true(service.list().connectors[0].connected)
  assert_eq(@connectors.github_auth(service).token, Some("from-settings"))
  ignore(service.action("disconnect", { id: row.id, attempt: None, }))
  assert_eq(@connectors.github_auth(service).token, None)
}
