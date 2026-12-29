///|
test "parse_position_suffix splits :line, :line:col, and #Lline suffixes" {
  @debug.assert_eq(@file_link.parse_position_suffix("artifact/demo.html:12"), {
    path: "artifact/demo.html",
    suffix: ":12",
    range: Some(Range(12, 1, 12, 1)),
  })
  @debug.assert_eq(
    @file_link.parse_position_suffix("artifact/demo.html:12:4"),
    {
      path: "artifact/demo.html",
      suffix: ":12:4",
      range: Some(Range(12, 4, 12, 4)),
    },
  )
  @debug.assert_eq(@file_link.parse_position_suffix("artifact/demo.html#L15"), {
    path: "artifact/demo.html",
    suffix: "#L15",
    range: Some(Range(15, 1, 15, 1)),
  })
  @debug.assert_eq(@file_link.parse_position_suffix("artifact/foo.html:10:2"), {
    path: "artifact/foo.html",
    suffix: ":10:2",
    range: Some(Range(10, 2, 10, 2)),
  })
  @debug.assert_eq(
    @file_link.parse_position_suffix("scratch/artifact/bar.html#L5"),
    {
      path: "scratch/artifact/bar.html",
      suffix: "#L5",
      range: Some(Range(5, 1, 5, 1)),
    },
  )
}

///|
test "parse_position_suffix preserves raw suffix spelling including leading zeros" {
  @debug.assert_eq(@file_link.parse_position_suffix("foo.mbt:0012:04"), {
    path: "foo.mbt",
    suffix: ":0012:04",
    range: Some(Range(12, 4, 12, 4)),
  })
  @debug.assert_eq(@file_link.parse_position_suffix("foo.mbt#L007"), {
    path: "foo.mbt",
    suffix: "#L007",
    range: Some(Range(7, 1, 7, 1)),
  })
}

///|
test "parse_position_suffix leaves invalid suffixes and empty base paths unchanged" {
  for
    unchanged in [
      "artifact/demo.html", "artifact/demo.html:0", "artifact/demo.html#L0", "artifact/demo.html:12:0",
      "artifact/demo.html:-1", "artifact/demo.html:abc", "artifact/demo.html#Labc",
      ":12", "#L15", "",
    ] {
    @debug.assert_eq(@file_link.parse_position_suffix(unchanged), {
      path: unchanged,
      suffix: "",
      range: None,
    })
  }
  // A zero line or empty `:line` base with a positive trailing `:col` falls
  // back to treating only the trailing `:col` as a line suffix.
  @debug.assert_eq(@file_link.parse_position_suffix("foo:0:4"), {
    path: "foo:0",
    suffix: ":4",
    range: Some(Range(4, 1, 4, 1)),
  })
  @debug.assert_eq(@file_link.parse_position_suffix(":12:4"), {
    path: ":12",
    suffix: ":4",
    range: Some(Range(4, 1, 4, 1)),
  })
}

///|
test "parse_terminal_file_url decodes URIs, Windows paths, and position ranges" {
  @debug.assert_eq(
    @file_link.parse_terminal_file_url("file:///work/project/src/cc/ast.mbt"),
    Some({ path: "/work/project/src/cc/ast.mbt", range: None, }),
  )
  @debug.assert_eq(
    @file_link.parse_terminal_file_url(
      "file:///work/project/src/cc/ast.mbt:228",
    ),
    Some({
      path: "/work/project/src/cc/ast.mbt",
      range: Some(Range(228, 1, 228, 1)),
    }),
  )
  @debug.assert_eq(
    @file_link.parse_terminal_file_url(
      "file:///work/project/src/cc/ast.mbt:228:12",
    ),
    Some({
      path: "/work/project/src/cc/ast.mbt",
      range: Some(Range(228, 12, 228, 12)),
    }),
  )
  @debug.assert_eq(
    @file_link.parse_terminal_file_url(
      "file:///work/project/src/cc/ast.mbt:228-240",
    ),
    Some({
      path: "/work/project/src/cc/ast.mbt",
      range: Some(Range(228, 1, 240, 1)),
    }),
  )
  @debug.assert_eq(
    @file_link.parse_terminal_file_url("file://localhost/work/src/main.mbt#L4"),
    Some({ path: "/work/src/main.mbt", range: Some(Range(4, 1, 4, 1)), }),
  )
  @debug.assert_eq(
    @file_link.parse_terminal_file_url(
      "FILE://LOCALHOST/work/src/main.mbt#L4-8",
    ),
    Some({ path: "/work/src/main.mbt", range: Some(Range(4, 1, 8, 1)), }),
  )
  @debug.assert_eq(
    @file_link.parse_terminal_file_url("file:///work/src/main.mbt#L12-L20"),
    Some({ path: "/work/src/main.mbt", range: Some(Range(12, 1, 20, 1)), }),
  )
  @debug.assert_eq(
    @file_link.parse_terminal_file_url(
      "file:///C:/Users/alice/project/src/main.mbt:15-18",
    ),
    Some({
      path: "/C:/Users/alice/project/src/main.mbt",
      range: Some(Range(15, 1, 18, 1)),
    }),
  )
  @debug.assert_eq(
    @file_link.parse_terminal_file_url(
      "file:///C:/Users/alice/project/src/main.mbt",
    ),
    Some({ path: "/C:/Users/alice/project/src/main.mbt", range: None, }),
  )
}

///|
test "parse_terminal_file_url preserves percent-encoded literal filenames" {
  @debug.assert_eq(
    @file_link.parse_terminal_file_url("file:///work/project/report%23L12"),
    Some({ path: "/work/project/report#L12", range: None, }),
  )
  @debug.assert_eq(
    @file_link.parse_terminal_file_url("file:///work/project/foo%3A10"),
    Some({ path: "/work/project/foo:10", range: None, }),
  )
  @debug.assert_eq(
    @file_link.parse_terminal_file_url("file:///work/project/foo%3A10:25"),
    Some({ path: "/work/project/foo:10", range: Some(Range(25, 1, 25, 1)), }),
  )
  @debug.assert_eq(
    @file_link.parse_terminal_file_url("file:///work/project/report%23L12#L5"),
    Some({ path: "/work/project/report#L12", range: Some(Range(5, 1, 5, 1)), }),
  )
}

///|
test "parse_terminal_file_url enforces hostname matching and device_hostname=None rules" {
  // Exact and `.local` <-> short-hostname equivalence (case-insensitive).
  @debug.assert_eq(
    @file_link.parse_terminal_file_url(
      "file://MacBook-Pro.local/work/my%20project/a%20b.mbt#L12-L20",
      device_hostname="MacBook-Pro.local",
    ),
    Some({ path: "/work/my project/a b.mbt", range: Some(Range(12, 1, 20, 1)), }),
  )
  @debug.assert_eq(
    @file_link.parse_terminal_file_url(
      "file://MacBook-Pro/work/src/main.mbt",
      device_hostname="macbook-pro.local",
    ),
    Some({ path: "/work/src/main.mbt", range: None, }),
  )
  @debug.assert_eq(
    @file_link.parse_terminal_file_url(
      "file://MacBook-Pro.local/work/src/main.mbt",
      device_hostname="MacBook-Pro",
    ),
    Some({ path: "/work/src/main.mbt", range: None, }),
  )
  // Empty and localhost authorities are always accepted regardless of hostname.
  @debug.assert_eq(
    @file_link.parse_terminal_file_url(
      "file:///work/src/main.mbt",
      device_hostname="workstation.local",
    ),
    Some({ path: "/work/src/main.mbt", range: None, }),
  )
  @debug.assert_eq(
    @file_link.parse_terminal_file_url(
      "file://localhost/work/src/main.mbt",
      device_hostname="workstation.local",
    ),
    Some({ path: "/work/src/main.mbt", range: None, }),
  )
  // Without a known device_hostname (or blank after trim), OSC 8 host
  // authorities are accepted for downstream workspace containment checks.
  @debug.assert_eq(
    @file_link.parse_terminal_file_url("file://dev-box.local/work/src/main.mbt"),
    Some({ path: "/work/src/main.mbt", range: None, }),
  )
  @debug.assert_eq(
    @file_link.parse_terminal_file_url(
      "file://dev-box.local/work/src/main.mbt",
      device_hostname="   ",
    ),
    Some({ path: "/work/src/main.mbt", range: None, }),
  )
  // Mismatched hostnames and multi-label `.local` equivalences are rejected.
  assert_true(
    @file_link.parse_terminal_file_url(
      "file://other.local/work/a.mbt",
      device_hostname="workstation.local",
    )
    is None,
  )
  assert_true(
    @file_link.parse_terminal_file_url(
      "file://sub.host.local/work/a.mbt",
      device_hostname="sub.host",
    )
    is None,
  )
}

///|
test "parse_terminal_file_url rejects malformed or unsafe URLs" {
  for
    rejected in [
      "https://example.com/a.mbt", "javascript:alert(1)", "file:///work/a.mbt?x=1",
      "file:///work/a.mbt#", "file:///work/a.mbt#bad-fragment", "file:///work/a.mbt#L0",
      "file:///work/a.mbt#L20-L10", "file:///work/a.mbt#L10-L0", "file://user@host/work/a.mbt",
      "file://host:8080/work/a.mbt", "file:///work/dir/", "file:///work/dir/:10",
      "file:///work\\a.mbt", "file:///work%5Ca.mbt",
    ] {
    assert_true(@file_link.parse_terminal_file_url(rejected) is None)
  }
}
