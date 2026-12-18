///|
#callsite(autofill(loc))
fn absolute_fixture(text : String, loc~ : SourceLoc) -> @pathx.Absolute raise {
  guard @pathx.Path(text).to_absolute() is Some(absolute) else {
    fail("test fixture \{text} was not absolute", loc~)
  }
  absolute
}

///|
test "absolute and relative containment use normalized component boundaries" {
  let root = @pathx.Path(".").resolve().join("proj")
  let root_with_slash = absolute_fixture("\{root}/")
  assert_true(root.contains(root))
  assert_true(root.contains(root_with_slash))
  assert_true(root_with_slash.contains(root))
  assert_true(root.contains(absolute_fixture("\{root}/tmp/../src/a.mbt")))
  assert_true(
    root_with_slash.contains(absolute_fixture("\{root}/tmp/../src/a.mbt")),
  )
  assert_false(root.contains(absolute_fixture("\{root}ect/a.mbt")))
  assert_false(root_with_slash.contains(absolute_fixture("\{root}ect/a.mbt")))
  assert_true(@pathx.Relative("src").contains(Relative("tmp/../src/a.mbt")))
  assert_false(@pathx.Relative("src").contains(Relative("src/../src2/a.mbt")))
}

///|
#cfg(not(platform="windows"))
test "path classification follows POSIX syntax" {
  assert_true(
    @pathx.Path("/ws/a.mbt").to_absolute() is Some(Absolute("/ws/a.mbt")),
  )
  assert_true(@pathx.Path("C:/ws/a.mbt").to_absolute() is None)
}

///|
#cfg(platform="windows")
test "path classification distinguishes Windows absolute and drive-relative paths" {
  assert_true(
    @pathx.Path("C:/ws/a.mbt").to_absolute() is Some(Absolute("C:/ws/a.mbt")),
  )
  assert_true(@pathx.Path("C:src\\a.mbt").to_absolute() is None)
}

///|
test "relative conversion preserves dot segments and rejects absolute paths" {
  assert_eq(
    @pathx.Path("src/../main.mbt").to_relative(),
    Some(Relative("src/../main.mbt")),
  )
  assert_true(@pathx.Path("/workspace").to_relative() is None)
}

///|
#cfg(not(platform="windows"))
test "POSIX relative conversion keeps backslashes in filenames" {
  assert_eq(
    @pathx.Path("dir\\name/./file").to_relative(),
    Some(Relative("dir\\name/./file")),
  )
}

///|
#cfg(not(platform="windows"))
test "relative_to preserves POSIX path identity" {
  let root = absolute_fixture("/ws")
  assert_eq(
    absolute_fixture("/ws/tmp/../dir\\name/a.mbt").relative_to(root~),
    Some(Relative("dir\\name/a.mbt")),
  )
  assert_true(absolute_fixture("/WS/src/a.mbt").relative_to(root~) is None)
  assert_false(
    absolute_fixture("/ws/dir\\name").contains(
      absolute_fixture("/ws/dir/name/a.mbt"),
    ),
  )
}

///|
#cfg(platform="windows")
test "relative_to ignores Windows root case and keeps relative component spelling" {
  let root = absolute_fixture("C:\\ws")
  assert_eq(
    absolute_fixture("c:/WS/tmp/../src/A.mbt").relative_to(root~),
    Some(Relative("src/A.mbt")),
  )
  assert_true(
    absolute_fixture("C:\\workspace\\a.mbt").relative_to(root~) is None,
  )
  assert_true(absolute_fixture("D:\\ws\\a.mbt").relative_to(root~) is None)
}

///|
test "relative paths name the root with zero segments" {
  let root = @pathx.Path(".").resolve()
  assert_eq(root.relative_to(root~), Some(@pathx.Relative::root()))
  assert_true(@pathx.Relative(".").normalize().is_root())
}

///|
#cfg(platform="windows")
test "Windows host paths convert separators before workspace normalization" {
  guard @pathx.Path("src\\tmp\\..\\main.mbt").to_relative() is Some(relative) else {
    fail("expected a relative host path")
  }
  assert_eq(relative, Relative("src/tmp/../main.mbt"))
  assert_eq(relative.normalize(), Relative("src/main.mbt"))
  assert_true(
    absolute_fixture("C:\\a\\.\\b\\..\\c").normalize() is Absolute("C:/a/c"),
  )
}

///|
#cfg(not(platform="windows"))
test "POSIX absolute paths round-trip through URI paths" {
  let absolute = absolute_fixture("/work/a b/#file.mbt")
  assert_eq(absolute.to_uri_path(), Some("/work/a b/#file.mbt"))
  assert_eq(
    @pathx.Absolute::parse_resource_path("/work/a b/#file.mbt"),
    absolute,
  )
}

///|
#cfg(not(platform="windows"))
test "resource URI conversion rejects double-rooted POSIX paths" {
  let absolute = absolute_fixture("//server/share/a.mbt")
  assert_true(absolute.to_uri_path() is None)
  try @pathx.Absolute::parse_resource_path("//server/share/a.mbt") catch {
    InvalidResourcePath => ()
  } noraise {
    _ => fail("expected an invalid resource path")
  }
}

///|
#cfg(platform="windows")
test "Windows drive paths round-trip through URI paths" {
  let absolute = absolute_fixture("C:\\work\\a b\\#file.mbt")
  assert_eq(absolute.to_uri_path(), Some("/c:/work/a b/#file.mbt"))
  let decoded = @pathx.Absolute::parse_resource_path("/C:/work/a b/#file.mbt")
  assert_eq(decoded.normalize(), absolute.normalize())
}

///|
#cfg(platform="windows")
test "resource URI conversion rejects UNC and root-relative Windows paths" {
  for path in ["\\\\server\\share\\a.mbt", "\\rooted\\a.mbt"] {
    assert_true(absolute_fixture(path).to_uri_path() is None)
  }
  for path in ["//server/share/a.mbt", "/rooted/a.mbt"] {
    try @pathx.Absolute::parse_resource_path(path) catch {
      InvalidResourcePath => ()
    } noraise {
      _ => fail("expected an invalid resource path")
    }
  }
}
