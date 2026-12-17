///|
test "workspace paths use slash separators on every platform" {
  assert_true(
    @pathx.Relative("src/tmp/../main.mbt").normalize() ==
    Relative("src/main.mbt"),
  )
  assert_true(
    @pathx.Relative("dir\\name/./file").normalize() ==
    Relative("dir\\name/file"),
  )
  assert_true(@pathx.Relative("a/..").normalize().is_root())
  assert_false(@pathx.Relative("dir").contains(Relative("dir\\name/file")))
  assert_eq(@pathx.Relative("dir\\name/../file").normalize(), Relative("file"))
}

///|
test "relative containment compares normalized components" {
  assert_true(@pathx.Relative("src").contains(Relative("src")))
  assert_true(@pathx.Relative("src").contains(Relative("src/")))
  assert_true(@pathx.Relative("src/").contains(Relative("src")))
  assert_true(@pathx.Relative("src/").contains(Relative("src/a.mbt")))
  assert_true(@pathx.Relative("src").contains(Relative("src/tmp/../a.mbt")))
  assert_false(
    @pathx.Relative("src").contains(Relative("src/tmp/../../src2/a.mbt")),
  )
  assert_false(@pathx.Relative("src").contains(@pathx.Relative::root()))
}

///|
test "relative root containment covers in-workspace paths only" {
  let root = @pathx.Relative::root()
  assert_true(root.contains(root))
  assert_true(root.contains(Relative(".")))
  assert_true(root.contains(Relative("./")))
  assert_true(root.contains(Relative("src/a.mbt")))
  assert_true(@pathx.Relative(".").contains(Relative("src/a.mbt")))
  assert_true(@pathx.Relative("./").contains(Relative("src/a.mbt")))
  assert_true(@pathx.Relative("a/../").contains(Relative("src/a.mbt")))
  assert_false(root.contains(Relative("..")))
  assert_false(root.contains(Relative("../a")))
  assert_false(root.contains(Relative("src/../../a")))
  assert_false(root.contains(Relative("/")))
  assert_false(root.contains(Relative("/etc/passwd")))
  assert_false(@pathx.Relative("/").contains(Relative("src/a.mbt")))
}

///|
test "relative containment handles parent-escaping and rooted paths" {
  assert_true(@pathx.Relative("..").contains(@pathx.Relative::root()))
  assert_true(@pathx.Relative("..").contains(Relative("src/a.mbt")))
  assert_true(@pathx.Relative("..").contains(Relative("..")))
  assert_true(@pathx.Relative("..").contains(Relative("../a")))
  assert_false(@pathx.Relative("..").contains(Relative("../..")))
  assert_false(@pathx.Relative("..").contains(Relative("../../a")))
  assert_true(@pathx.Relative("../..").contains(Relative("..")))
  assert_true(@pathx.Relative("../..").contains(Relative("../a")))
  assert_false(@pathx.Relative("../a").contains(@pathx.Relative::root()))
  assert_false(@pathx.Relative("../a").contains(Relative("src")))
  assert_true(@pathx.Relative("../a").contains(Relative("../a/b")))
  assert_false(@pathx.Relative("../a").contains(Relative("../ab")))
  assert_true(@pathx.Relative("/").contains(Relative("/a")))
  assert_true(@pathx.Relative("/a/").contains(Relative("/a")))
  assert_true(@pathx.Relative("/a/").contains(Relative("/a/b")))
  assert_false(@pathx.Relative("/a").contains(Relative("/ab")))
}

///|
test "preserve URI directory separators and unresolved parent segments" {
  assert_eq(@pathx.Relative("a/../").normalize(), Relative("./"))
  assert_eq(@pathx.Relative("../../a//b/").normalize(), Relative("../../a/b/"))
  assert_eq(@pathx.Relative("/../a").normalize(), Relative("/a"))
}
