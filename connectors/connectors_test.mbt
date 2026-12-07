///|
async test "a late poll or cancel cannot retire the replacement login" {
  let dir = @fs.tmpdir(prefix="connectors-login-")
  defer @fs.remove(dir, recursive=true)
  let old_dir = @env.get_env_var("OPENSEEK_OAUTH_DIR")
  @env.set_env_var("OPENSEEK_OAUTH_DIR", "\{dir}/tokens")
  defer (if old_dir is Some(path) {
    @env.set_env_var("OPENSEEK_OAUTH_DIR", path)
  } else {
    @env.unset_env_var("OPENSEEK_OAUTH_DIR")
  })
  @fs.mkdir("\{dir}/skills/example", recursive=true)
  @fs.write_text(
    "\{dir}/skills/example/SKILL.md",
    "---\nname: example\ndescription: test\n---\n",
  )
  @fs.write_text(
    "\{dir}/skills/example/mcp.json",
    (
      #|{"mcpServers":{"example":{"url":"https://example.com/mcp","oauth":{"grantType":"authorization_code","issuer":"https://example.com"}}}}
    ),
  )
  @async.with_task_group(group => {
    let wait : @async.Queue[Unit] = Queue(kind=Blocking(1))
    let service = @openseek_connectors.Service(Some("\{dir}/skills"), begin_browser=(
      group,
      _,
      _,
      _,
    ) => {
      (
        "https://example.com/login",
        group.spawn(no_wait=true, allow_failure=true, () => wait.get()),
      )
    })
    service.attach(group)
    let id = service.list().connectors[0].id
    let request : @types.ConnectorRequest = { id, attempt: None, }
    assert_false(service.has_pending_login())
    let first = service.action("connect", request).authorization.unwrap()
    let second = service.action("connect", request).authorization.unwrap()
    assert_not_eq(first.attempt, second.attempt)
    let stale = { ..request, attempt: Some(first.attempt), }
    assert_true(service.action("poll", stale).error is Some(_))
    assert_eq(service.action("cancel", stale).error, None)
    assert_true(service.has_pending_login())
    let current = { ..request, attempt: Some(second.attempt), }
    assert_eq(service.action("poll", current).authorization, Some(second))
    assert_eq(service.action("cancel", current).error, None)
    assert_false(service.has_pending_login())
    assert_true(service.action("poll", current).error is Some(_))
  })
}

///|
async test "sources callback uses stable_id_prefix and deduplicates MCP servers by ascending precedence" {
  let dir = @fs.tmpdir(prefix="connectors-sources-")
  defer @fs.remove(dir, recursive=true)
  @fs.mkdir("\{dir}/low", recursive=true)
  @fs.write_text("\{dir}/low/SKILL.md", "---\nname: low\n---\n")
  @fs.write_text(
    "\{dir}/low/mcp.json",
    (
      #|{"mcpServers":{"shared":{"command":"low-cmd"},"low-only":{"command":"a"}}}
    ),
  )
  @fs.mkdir("\{dir}/plugin/1.0.0", recursive=true)
  @fs.write_text("\{dir}/plugin/1.0.0/SKILL.md", "---\nname: high\n---\n")
  @fs.write_text(
    "\{dir}/plugin/1.0.0/mcp.json",
    (
      #|{"mcpServers":{"shared":{"command":"high-cmd"}}}
    ),
  )
  let service = @openseek_connectors.Service(None, sources=() => {
    [
      { name: "low", path: "\{dir}/low/SKILL.md", stable_id_prefix: None, },
      {
        name: "acme/high:high",
        path: "\{dir}/plugin/1.0.0/SKILL.md",
        stable_id_prefix: Some("acme/high@mooncakes"),
      },
    ]
  })
  let listed = service.list()
  assert_eq(listed.error, None)
  assert_eq(listed.connectors.length(), 2)
  let shared = listed.connectors
    .iter()
    .find_first(c => c.name == "shared")
    .unwrap()
  assert_eq(shared.id, "acme/high@mooncakes#shared")
  assert_eq(shared.skill, "acme/high:high")
  assert_eq(shared.source, "\{dir}/plugin/1.0.0/mcp.json")
  let low_only = listed.connectors
    .iter()
    .find_first(c => c.name == "low-only")
    .unwrap()
  assert_eq(low_only.id, "\{dir}/low/mcp.json#low-only")
}
