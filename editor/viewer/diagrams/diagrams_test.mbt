///|
async fn test_register_and_unregister() -> Unit {
  assert_false(@diagrams.is_configured(Diago))
  assert_true(@diagrams.try_get(Diago) is None)
  @diagrams.register(Diago, Renderer(source => Some("<svg>\{source}</svg>")))
  defer @diagrams.unregister(Diago)
  assert_true(@diagrams.is_configured(Diago))
  assert_false(@diagrams.is_configured(Uml))
  guard @diagrams.try_get(Diago) is Some(renderer) else {
    fail("expected registered Diago renderer")
  }
  assert_eq(renderer.render("a -> b"), Some("<svg>a -> b</svg>"))
  assert_true(@diagrams.load(Uml) is None)
  @diagrams.unregister(Diago)
  assert_false(@diagrams.is_configured(Diago))
  assert_true(@diagrams.try_get(Diago) is None)
}

///|
async fn test_register_lazy_caches_result() -> Unit {
  let calls = Ref(0)
  let loader = @diagrams.LazyModule::new(() => {
    calls.val += 1
    let _ = js_defer_int(1).wait()
    @diagrams.Renderer(source => Some("<svg>\{source}</svg>"))
  })
  @diagrams.register_lazy(Uml, loader)
  defer @diagrams.unregister(Uml)
  assert_true(@diagrams.is_configured(Uml))
  assert_true(@diagrams.try_get(Uml) is None)
  guard @diagrams.load(Uml) is Some(renderer) else {
    fail("expected lazy Uml renderer to load")
  }
  assert_eq(renderer.render("A -> B"), Some("<svg>A -> B</svg>"))
  assert_eq(calls.val, 1)
  guard @diagrams.try_get(Uml) is Some(cached) else {
    fail("expected cached Uml renderer after load")
  }
  assert_eq(cached.render("C -> D"), Some("<svg>C -> D</svg>"))
  assert_eq(calls.val, 1)
}

///|
async fn test_load_distinguishes_unregistered_from_errors() -> Unit {
  assert_true(@diagrams.load(Mbti) is None)
  let loader = @diagrams.LazyModule::new(() => {
    let _ = js_defer_int(1).wait()
    raise LoadFailed
  })
  @diagrams.register_lazy(Mbti, loader)
  defer @diagrams.unregister(Mbti)
  let err = @test.expect_error_async(() => @diagrams.load(Mbti))
  assert_true(err is LoadFailed)
  assert_true(@diagrams.try_get(Mbti) is None)
}

///|
async fn test_use_module_validation_and_shared_load() -> Unit {
  defer @diagrams.unregister(Diago)
  defer @diagrams.unregister(Uml)
  defer @diagrams.unregister(Mbti)
  defer @diagrams.unregister(PackageDeps)

  // Invalid / non-resolvable URL fails through the error channel instead of
  // throwing an uncaught synchronous JS exception.
  @diagrams.use_module("http://[invalid")
  ignore(@test.expect_error_async(() => @diagrams.load(Diago)))
  assert_true(@diagrams.try_get(Diago) is None)

  // A module missing any required export is rejected and never cached as ready.
  @diagrams.use_module(
    "data:text/javascript,export function render_diago(s){return '<svg>'+s+'</svg>';}",
  )
  ignore(@test.expect_error_async(() => @diagrams.load(Mbti)))
  assert_true(@diagrams.try_get(Mbti) is None)
  assert_true(@diagrams.try_get(Diago) is None)

  // A valid ES module with all four exports loads once and populates every kind.
  @diagrams.use_module(
    "data:text/javascript,export function render_diago(s){return '<svg>d:'+s+'</svg>';}export function render_uml(s){return '<svg>u:'+s+'</svg>';}export function render_mbti(s){return '<svg>m:'+s+'</svg>';}export function render_package_deps(s){return '<svg>p:'+s+'</svg>';}",
  )
  guard @diagrams.load(Diago) is Some(diago) else {
    fail("expected Diago renderer from ES module")
  }
  assert_eq(diago.render("a"), Some("<svg>d:a</svg>"))
  guard @diagrams.try_get(Mbti) is Some(mbti) else {
    fail("expected Mbti renderer to be synchronously ready after shared load")
  }
  assert_eq(mbti.render("b"), Some("<svg>m:b</svg>"))
}

///|
async test "diagram registry lifecycle" {
  test_register_and_unregister()
  test_register_lazy_caches_result()
  test_load_distinguishes_unregistered_from_errors()
  test_use_module_validation_and_shared_load()
}
