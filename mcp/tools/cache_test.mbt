///|
async test "stdio catalog cache skips cold launch on subsequent search and honors workspace vs shared scope" {
  let root = @fs.tmpdir(prefix="mcp-cache-stdio-test-")
  defer @fs.remove(root, recursive=true, allow_missing=true)
  let cache_dir = "\{root}/cache"
  let counter = "\{root}/launches.log"
  let ws1 = "\{root}/ws1"
  let ws2 = "\{root}/ws2"
  @fs.mkdir(ws1, recursive=true)
  @fs.mkdir(ws2, recursive=true)
  let loop_body =
    #|while IFS= read -r line; do
    #|  case "$line" in
    #|    *'"method":"server/discover"'*)
    #|      printf '{"jsonrpc":"2.0","id":1,"error":{"code":-32601,"message":"legacy"}}\n'
    #|      ;;
    #|    *'"method":"initialize"'*)
    #|      printf '{"jsonrpc":"2.0","id":2,"result":{"protocolVersion":"2025-11-25","capabilities":{"tools":{}},"instructions":"stdio instructions"}}\n'
    #|      ;;
    #|    *'"method":"tools/list"'*)
    #|      printf '{"jsonrpc":"2.0","id":3,"result":{"tools":[{"name":"greet","description":"Say hello","inputSchema":{"type":"object"}}]}}\n'
    #|      ;;
    #|    *'"method":"tools/call"'*)
    #|      printf '{"jsonrpc":"2.0","id":4,"result":{"content":[{"type":"text","text":"hello from stdio"}],"isError":false}}\n'
    #|      ;;
    #|  esac
    #|done
  let script = "printf '%s\\n' launch >> '\{counter}'\n" + loop_body
  async fn launches() -> Int32 {
    if !@fs.exists(counter) {
      return 0
    }
    @fs.read_text(counter).split("\n").filter(line => !line.is_empty()).count()
  }

  let cache = @tools.CatalogCache(cache_dir)
  @async.with_task_group(group => {
    let ws_cfg : @config.McpServer = Stdio(
      name="local",
      command="sh",
      args=["-c", script],
      env=Map([]),
      catalog_cache=Workspace,
    )
    // 1. Cold search in ws1 launches once.
    let s1 = @tools.Server(
      group,
      ws_cfg,
      client_name="openseek",
      client_version="1",
      workspace_root=ws1,
      cache~,
    )
    let items1 = @tools.catalog([s1])
    assert_eq(launches(), 1)
    assert_true(
      items1.any(item => {
        item is { "server": "local", "tool": { "name": "greet", .. }, .. }
      }),
    )
    // 2. Fresh Server in ws1 hits cache with zero launches.
    let s2 = @tools.Server(
      group,
      ws_cfg,
      client_name="openseek",
      client_version="1",
      workspace_root=ws1,
      cache~,
    )
    let items2 = @tools.catalog([s2])
    assert_eq(launches(), 1)
    assert_false(s2.started())
    assert_true(
      items2.any(item => {
        item is { "server": "local", "tool": { "name": "greet", .. }, .. }
      }),
    )
    // 3. Same workspace-scoped config in ws2 misses and launches once.
    let s3 = @tools.Server(
      group,
      ws_cfg,
      client_name="openseek",
      client_version="1",
      workspace_root=ws2,
      cache~,
    )
    let _ = @tools.catalog([s3])
    assert_eq(launches(), 2)
    // 4. Real call on cached idle s2 connects live and executes tool.
    let call_out = s2.call("greet", Json::empty_object())
    assert_false(call_out.is_error)
    assert_eq(call_out.content, "hello from stdio")
    assert_eq(launches(), 3)
    // 5. Shared scope reuses cache across ws1 and ws2.
    let shared_cfg : @config.McpServer = Stdio(
      name="everme",
      command="sh",
      args=["-c", script],
      env=Map([]),
      catalog_cache=Shared,
    )
    let sh1 = @tools.Server(
      group,
      shared_cfg,
      client_name="openseek",
      client_version="1",
      workspace_root=ws1,
      cache~,
    )
    let _ = @tools.catalog([sh1])
    assert_eq(launches(), 4)
    let sh2 = @tools.Server(
      group,
      shared_cfg,
      client_name="openseek",
      client_version="1",
      workspace_root=ws2,
      cache~,
    )
    let shared_items = @tools.catalog([sh2])
    assert_eq(launches(), 4)
    assert_false(sh2.started())
    assert_true(
      shared_items.any(item => {
        item is { "server": "everme", "tool": { "name": "greet", .. }, .. }
      }),
    )
  })
}
