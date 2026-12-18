///|
async test "remote queries reject unknown operations and client overrides before invoking Moon" {
  let root = @pathx.Path(".").resolve()
  let workspace = @remote.Workspace(
    root~,
    core=root,
    command="unused",
    check_file=(_, path) => {
      if path == "link.mbt" {
        raise @remote.RequestError(403, "inaccessible")
      }
      path
    },
    publish=(_, _) => fail("unexpected event"),
  )
  for
    (operation, body, expected) in [
      ("watch", Json::null(), 404),
      ("workspace-symbols", { "root": "/tmp", "query": "" }, 400),
      ("workspace-symbols", { "query": 3 }, 400),
      ("diagnostics", { "path": "a.mbt" }, 400),
      (
        "hover",
        { "source": "workspace", "path": "a.mbt", "line": -1, "character": 0 },
        400,
      ),
      ("package-graph", { "source": "stdlib", "path": "moon.mod" }, 400),
      (
        "definition",
        { "source": "workspace", "path": "link.mbt", "line": 1, "column": 1 },
        403,
      ),
    ] {
    let status = try {
      ignore(workspace.query(operation, body))
      200
    } catch {
      @remote.RequestError(status, _) => status
      err => raise err
    }
    assert_eq(status, expected)
  }
}

///|
async test "a subsequent remote check clears diagnostics for a deleted sibling" {
  let dir = @fs.tmpdir(prefix="remote-diagnostics-")
  defer @fs.remove(dir, recursive=true)
  let root = @pathx.Path(@fs.realpath(dir)).resolve()
  @fs.write_text(dir + "/moon.mod", "name = \"example/check\"")
  @fs.write_text(dir + "/moon.pkg", "")
  @fs.write_text(dir + "/a.mbt", "pub fn a() -> Int { 1 }")
  @fs.write_text(dir + "/b.mbt", "pub fn b() -> Int { false }")
  let events = []
  let workspace = @remote.Workspace(
    root~,
    core=root,
    command="moon",
    check_file=(_, path) => {
      if !@fs.exists(dir + "/" + path) {
        raise @remote.RequestError(404, path)
      }
      path
    },
    publish=(name, data) => events.push((name, data)),
  )
  async fn check() -> Unit {
    ignore(
      workspace.query("diagnostics", { "source": "workspace", "path": "a.mbt" }),
    )
  }
  check()
  assert_true(
    events.any(e => {
      e
      is (
        "diagnostics",
        { "path": String("b.mbt"), "diagnostics": Array([_, ..]), .. },
      )
    }),
  )
  events.clear()
  @fs.remove(dir + "/b.mbt")
  check()
  assert_true(
    events.any(e => {
      e
      is (
        "diagnostics",
        { "path": String("b.mbt"), "diagnostics": Array([]), .. },
      )
    }),
  )
}
