///|
test "excluded directory policy distinguishes basenames from descendants" {
  assert_false(@policy.excludes_descendant("target"))
  assert_false(@policy.excludes_descendant("src/.git"))
  assert_true(@policy.excludes_descendant("target/cache"))
  assert_true(@policy.excludes_descendant("src/.git/config"))
  assert_true(@policy.excludes_descendant(".proton-home/store/cef"))
  assert_true(
    @policy.excludes_descendant("desktop/seekmoon/web/assets/frontend.js"),
  )
  assert_true(@policy.excludes_descendant(".cef-cache/Default/Cache"))
  assert_false(@policy.excludes_descendant("seekmoon"))
  assert_false(@policy.excludes_descendant("src/main.mbt"))
}
