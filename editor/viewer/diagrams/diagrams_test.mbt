///|
fn wasm_data_url(wasm : Bytes) -> String {
  "data:application/wasm;base64," + @base64.encode(wasm)
}

///|
/// Minimal Wasm module exporting only `render_diago` (missing the other three):
/// ```wat
/// (module
///   (func (export "render_diago") (param externref) (result externref)
///     (local.get 0)))
/// ```
let partial_wasm : Bytes = b"\x00asm\x01\x00\x00\x00\x01\x06\x01`\x01o\x01o\x03\x02\x01\x00\x07\x10\x01\x0crender_diago\x00\x00\x0a\x06\x01\x04\x00 \x00\x0b"

///|
/// Minimal WasmGC + `wasm:js-string` + `importedStringConstants: "_"` module
/// exporting all four `render_*` entry points:
/// ```wat
/// (module
///   (import "wasm:js-string" "concat" (func $c (param externref externref) (result (ref extern))))
///   (import "_" "<svg>d:" (global $d (ref extern)))
///   (import "_" "<svg>u:" (global $u (ref extern)))
///   (import "_" "<svg>m:" (global $m (ref extern)))
///   (import "_" "<svg>p:" (global $p (ref extern)))
///   (import "_" "</svg>"  (global $end (ref extern)))
///   (func (export "render_diago") (param externref) (result externref)
///     (call $c (call $c (global.get $d) (local.get 0)) (global.get $end)))
///   ;; render_uml / render_mbti / render_package_deps use $u / $m / $p)
/// ```
let stub_diagrams_wasm : Bytes = b"\x00asm\x01\x00\x00\x00\x01\x0d\x02`\x02oo\x01do`\x01o\x01o\x02^\x06\x0ewasm:js-string\x06concat\x00\x00\x01_\x07<svg>d:\x03do\x00\x01_\x07<svg>u:\x03do\x00\x01_\x07<svg>m:\x03do\x00\x01_\x07<svg>p:\x03do\x00\x01_\x06</svg>\x03do\x00\x03\x05\x04\x01\x01\x01\x01\x07A\x04\x0crender_diago\x00\x01\x0arender_uml\x00\x02\x0brender_mbti\x00\x03\x13render_package_deps\x00\x04\x0a5\x04\x0c\x00#\x00 \x00\x10\x00#\x04\x10\x00\x0b\x0c\x00#\x01 \x00\x10\x00#\x04\x10\x00\x0b\x0c\x00#\x02 \x00\x10\x00#\x04\x10\x00\x0b\x0c\x00#\x03 \x00\x10\x00#\x04\x10\x00\x0b"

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

  // A Wasm module missing any required export is rejected and never cached as ready.
  @diagrams.use_module(wasm_data_url(partial_wasm))
  ignore(@test.expect_error_async(() => @diagrams.load(Mbti)))
  assert_true(@diagrams.try_get(Mbti) is None)
  assert_true(@diagrams.try_get(Diago) is None)

  // A valid WasmGC module with all four exports loads once and populates every kind.
  @diagrams.use_module(wasm_data_url(stub_diagrams_wasm))
  guard @diagrams.load(Diago) is Some(diago) else {
    fail("expected Diago renderer from WasmGC module")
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
