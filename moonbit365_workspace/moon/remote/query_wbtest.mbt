///|
async test "remote locations keep source, coordinates and test flag for authorized targets" {
  let base = @pathx.Path(".").resolve()
  let root = base.join(@pathx.Relative("workspace"))
  let core = base.join(@pathx.Relative("core"))
  let row : @types.MoonIdeLocation = {
    path: root.join(@pathx.Relative("app.mbt")).to_string(),
    start_line: 1,
    start_column: 2,
    end_line: 3,
    end_column: 4,
    is_test: Some(true),
  }
  let rows = locations(
    [
      row,
      { ..row, path: core.join(@pathx.Relative("lib.mbt")).to_string(), },
      { ..row, path: root.join(@pathx.Relative("gone.mbt")).to_string(), },
      { ..row, path: base.join(@pathx.Relative("other.mbt")).to_string(), },
    ],
    root,
    core,
    (_, path) => path != "gone.mbt",
  )
  assert_eq(rows.length(), 2)
  assert_true(
    rows[0]
    is {
      "source": String("workspace"),
      "path": String("app.mbt"),
      "is_test": True,
      ..
    },
  )
  assert_true(
    rows[1]
    is {
      "source": String("stdlib"),
      "path": String("lib.mbt"),
      "end_column": Number(4, ..),
      ..
    },
  )
}
