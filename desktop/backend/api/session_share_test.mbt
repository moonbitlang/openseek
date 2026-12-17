///|
async test "share progress is scoped to the requesting endpoint catalog" {
  let dir : @pathx.Path = Path(@fs.tmpdir(prefix="openseek-share-progress-"))
  defer @fs.remove(dir.to_string(), recursive=true)
  let store = signed_in_store(dir)
  let state = @api.ApiState(engine="unused-test-engine", auth=store)
  let hub : @async.Queue[@protocol.Notification] = Queue(kind=Blocking(8))
  let subscription = state.subscribe(hub, map=value => Some(value), on_lag=sub => {
    sub.close()
  })
  defer subscription.close()
  let first : Array[@protocol.SessionShareProgress] = []
  let second : Array[@protocol.SessionShareProgress] = []
  let catalogs = [
    @api.endpoints(state, HostConnection(), local_share=true, on_share_progress=payload => {
      first.push(payload)
    }),
    @api.endpoints(state, HostConnection(), local_share=true, on_share_progress=payload => {
      second.push(payload)
    }),
    @api.endpoints(state, HostConnection(), local_share=true, on_share_progress=_ => {
      raise @host.HostError("notification failed")
    }),
  ]
  for index, catalog in catalogs {
    guard catalog
      .iter()
      .find_first(endpoint => endpoint.name() == "session.share")
      is Some(endpoint) else {
      fail("missing share endpoint")
    }
    let payload : @protocol.SessionSharePayload = {
      generation: index + 1,
      idempotency_key: "a".repeat(64),
      authorization: LocalAccount(user_id="123"),
      source: {
        session: "test",
        workspace: dir.to_string(),
        title: "Test",
        archived: false,
      },
    }
    let reply : @protocol.SessionShareReply = @json.from_json(
      endpoint.invoke(payload.to_json()),
    )
    guard reply is Failed(message~) else { fail("expected missing visualizer") }
    // A broken progress sink cannot replace the authoritative export error.
    assert_true(message.contains("no bundled session visualizer"))
    assert_eq(first.length(), 1)
    assert_eq(second.length(), if index == 0 { 0 } else { 1 })
  }
  assert_eq(first[0].generation, 1)
  assert_true(first[0].progress is Preparing)
  assert_eq(second[0].generation, 2)
  assert_true(second[0].progress is Preparing)
  assert_true(hub.try_get() is None)
}

///|
async test "remote share calls cannot select the host account" {
  let dir : @pathx.Path = Path(@fs.tmpdir(prefix="openseek-share-authority-"))
  defer @fs.remove(dir.to_string(), recursive=true)
  let store = signed_in_store(dir)
  let state = @api.ApiState(engine="unused-test-engine", auth=store)
  let original = store.account()
  for (local_share, user_id) in [(false, "123"), (true, "other-account")] {
    let request : @protocol.SessionSharePayload = {
      generation: 1,
      idempotency_key: "c".repeat(64),
      authorization: LocalAccount(user_id~),
      source: {
        session: "test",
        workspace: ".",
        title: "Test",
        archived: false,
      },
    }
    let reply : @protocol.SessionShareReply = @json.from_json(
      invoke_shared(state, "session.share", request.to_json(), local_share~),
    )
    assert_true(reply is Failed(_))
    assert_true(store.account() == original)
  }
}
