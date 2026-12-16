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
  assert_true(@pathx.Relative("src").contains(Relative("src/tmp/../a.mbt")))
  assert_false(
    @pathx.Relative("src").contains(Relative("src/tmp/../../src2/a.mbt")),
  )
}

///|
test "preserve URI directory separators and unresolved parent segments" {
  assert_eq(@pathx.Relative("a/../").normalize(), Relative("./"))
  assert_eq(@pathx.Relative("../../a//b/").normalize(), Relative("../../a/b/"))
  assert_eq(@pathx.Relative("/../a").normalize(), Relative("/a"))
}
