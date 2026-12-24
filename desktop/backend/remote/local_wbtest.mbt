///|
test "routes: the entry, the console's account routes, then the bundle" {
  assert_true(
    route(Get, "/?device=host&token=sesame", entry="index.html") is Home,
  )
  assert_true(route(Get, "/?token=sesame", entry="index.html") is Home)
  assert_true(route(Get, "/", entry="index.html") is Home)
  assert_true(route(Get, "/?device=host", entry="index.html") is Home)
  assert_true(route(Get, "/v1/auth/me", entry="index.html") is AuthMe)
  assert_true(route(Get, "/v1/devices", entry="index.html") is Devices)
  assert_true(route(Post, "/v1/auth/logout", entry="index.html") is Logout)
  assert_true(route(Get, "/v1/auth/login", entry="index.html") is Login)
  assert_true(
    route(Post, "/v1/devices", entry="index.html") is MethodNotAllowed,
  )
  assert_false(route(Get, "/v1/auth/logout", entry="index.html") is Logout)
  assert_true(
    route(Get, "/v1/devices/host/ws", entry="index.html") is DeviceSocket,
  )
  assert_false(
    route(Get, "/v1/devices/d_other/ws", entry="index.html") is DeviceSocket,
  )
  assert_true(
    route(Get, "/frontend.js", entry="index.html") is Static("frontend.js"),
  )
  // The push worker is a root file, so its default scope is `/`.
  assert_true(route(Get, "/sw.js", entry="index.html") is Static("sw.js"))
  assert_eq(content_type("sw.js"), "text/javascript; charset=utf-8")
  assert_true(
    route(Get, "/mermaid/chunks/x.mjs", entry="index.html")
    is Static("mermaid/chunks/x.mjs"),
  )
}

///|
test "static routes reject traversal and hidden names" {
  assert_true(static_asset_route("/../secret", entry="index.html") is None)
  assert_true(
    static_asset_route("/fonts/../../etc/passwd", entry="index.html") is None,
  )
  assert_true(static_asset_route("/.hidden", entry="index.html") is None)
  assert_true(static_asset_route("//double", entry="index.html") is None)
  assert_true(static_asset_route("no-slash", entry="index.html") is None)
  // Windows reads these as separators and drive or stream markers.
  assert_true(
    static_asset_route("/safe\\..\\..\\Users\\x\\secret", entry="index.html")
    is None,
  )
  assert_true(static_asset_route("/C:/Users/x", entry="index.html") is None)
  assert_true(
    static_asset_route("/frontend.js:stream", entry="index.html") is None,
  )
}

///|
test "content types cover the bundled asset set" {
  assert_eq(content_type("index.html"), "text/html; charset=utf-8")
  assert_eq(content_type("frontend.js"), "text/javascript; charset=utf-8")
  assert_eq(
    content_type("mermaid/mermaid.esm.min.mjs"),
    "text/javascript; charset=utf-8",
  )
  assert_eq(content_type("viewer.css"), "text/css; charset=utf-8")
  assert_eq(content_type("codicon.ttf"), "font/ttf")
  assert_eq(content_type("unknown.bin"), "application/octet-stream")
}

///|
test "stable application paths serve the application document" {
  for path in ["/cloud", "/cloud/session/s1"] {
    assert_true(route(Get, path, entry="index.html") is ApplicationPage)
  }
  assert_true(
    route(Get, "/device/host/chat/session/s1", entry="index.html")
    is ApplicationPage,
  )
  assert_true(
    route(Get, "/frontend.js", entry="index.html") is Static("frontend.js"),
  )
}
