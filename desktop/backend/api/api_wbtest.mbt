///|
test "remote endpoint catalog has one entry per command name" {
  let state = ApiState::ApiState(engine="unused")
  let connection = @host.HostConnection()
  let names : Array[String] = []
  for endpoint in endpoints(state, connection) {
    let name = endpoint.name()
    if names.contains(name) {
      fail("duplicate endpoint: " + name)
    }
    names.push(name)
  }
  assert_false(names.is_empty())
  // Window-local commands stay out of the shared/remote endpoint catalog.
  assert_false(names.contains("host.connect"))
  assert_false(names.contains("shell.open_external"))
}
