///|
test "excluded directory policy distinguishes basenames from descendants" {
  assert_false(@policy.excludes_descendant("target"))
  assert_false(@policy.excludes_descendant("src/.git"))
  assert_true(@policy.excludes_descendant("target/cache"))
  assert_true(@policy.excludes_descendant("src/.git/config"))
  assert_false(@policy.excludes_descendant("src/main.mbt"))
}
