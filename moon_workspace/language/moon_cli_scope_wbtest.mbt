///|
async test "standalone script checks do not require or inherit a module" {
  let dir = @fs.tmpdir(prefix="openseek-script-scope-")
  defer @fs.remove(dir, recursive=true)
  let root = @pathx.Path(dir).resolve()
  let scripts = root.join("scripts")
  @fs.mkdir(scripts.to_string())
  let file = scripts.join("-run.mbtx")
  guard moon_cli_scope(root, file) is Some(script) else {
    fail("a standalone script must work without a module")
  }
  assert_true(script is Script(path) && path == file)
  assert_eq(script.cwd(), scripts)
  assert_eq(script.check_args(), ["check", "--output-json", file.to_string()])
  assert_true(moon_cli_scope(root, scripts.join("lib.mbt")) is None)
  @fs.write_text(
    root.join("moon.mod").to_string(),
    "name = \"test/module\"",
    create_mode=CreateOrTruncate,
  )
  @fs.write_text(
    scripts.join("moon.pkg").to_string(),
    "",
    create_mode=CreateOrTruncate,
  )
  assert_true(moon_cli_scope(root, file) == Some(script))
  guard moon_cli_scope(root, scripts.join("lib.mbt")) is Some(module_scope) else {
    fail("ordinary source must still check its module")
  }
  assert_eq(module_scope.cwd(), root)
  assert_eq(module_scope.check_args(), ["check", "--output-json"])
  // The actual diagnostic cache must distinguish all three check owners.
  let state = MoonCliState(lookup=(_, _) => None, toolchain=() => {
    raise Unavailable("unused")
  })
  state.published.set(script, [file])
  state.published.set(module_scope, [scripts.join("lib.mbt")])
  guard moon_cli_scope(root, scripts.join("other.mbtx")) is Some(other) else {
    fail("expected sibling script scope")
  }
  state.published.set(other, [])
  assert_eq(state.published.get(script), Some([file]))
  assert_eq(state.published.get(module_scope), Some([scripts.join("lib.mbt")]))
}

///|
async test "a symbol search keeps completed modules at its deadline" {
  if @async.platform is Windows {
    return
  }
  let dir = @fs.tmpdir(prefix="openseek-symbol-deadline-")
  defer @fs.remove(dir, recursive=true)
  let root = @pathx.Path(@fs.realpath(dir)).resolve()
  for name in ["a", "b"] {
    let module_dir = root.join(@pathx.Relative(name)).to_string()
    @fs.mkdir(module_dir)
    @fs.write_text(module_dir + "/moon.mod", "name = \"test/" + name + "\"")
    @fs.write_text(
      module_dir + "/ide",
      if name == "a" {
        (
          #|echo '[{"name":"hidden","location":{"path":"missing.mbt"}},{"name":"visible","location":{"path":"file.mbt"}}]'
        )
      } else {
        "exec sleep 10"
      },
    )
  }
  let state = MoonCliState(lookup=(_, _) => Some(root), toolchain=() => {
    command: "/bin/sh",
    env: None,
    stdlib_root: None,
  })
  let reply = workspace_symbols(
    state,
    { session: "s", root: root.to_string(), query: "", },
    timeout_ms=1000,
    accept_path=path => path == "a/file.mbt",
  )
  assert_eq(reply.symbols.map(row => (row.name, row.path)), [
    ("visible", "a/file.mbt"),
  ])
}

///|
async test "checking one file publishes sibling diagnostics and later clears" {
  let dir = @fs.tmpdir(prefix="openseek-diagnostic-push-")
  defer @fs.remove(dir, recursive=true)
  let root = @pathx.Path(@fs.realpath(dir)).resolve()
  @fs.write_text(dir + "/moon.mod", "name = \"test/diagnostic_push\"")
  @fs.write_text(dir + "/moon.pkg", "")
  @fs.write_text(dir + "/a.mbt", "pub fn first() -> Int { 1 }")
  @fs.write_text(dir + "/b.mbt", "pub fn second() -> Int { true }")
  let state = MoonCliState(lookup=(_, _) => Some(root), toolchain=() => {
    command: "moon",
    env: None,
    stdlib_root: None,
  })
  let payload : @protocol.LspOpenPayload = {
    session: "s",
    root: root.resource_path(),
    path: "a.mbt",
  }
  let pushes : Array[DiagnosticsPush] = []
  let reply = lsp_open(state, payload, publish=push => pushes.push(push))
  assert_true(reply.diagnostics is Some([]))
  assert_true(pushes.any(p => p.path == "b.mbt" && !p.diagnostics.is_empty()))
  pushes.clear()
  @fs.write_text(dir + "/b.mbt", "pub fn second() -> Int { 2 }")
  ignore(lsp_open(state, payload, publish=push => pushes.push(push)))
  assert_true(pushes.any(p => p.path == "b.mbt" && p.diagnostics.is_empty()))
}
