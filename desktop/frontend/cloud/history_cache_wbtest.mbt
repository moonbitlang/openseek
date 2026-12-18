///|
test "a late persistent cache read cannot replace a fresh Cloud page" {
  let state = progress_test_state()
  let cache = metadata_update(state, Open("session"))
  let cache_request = cache.conversations["session"].request
  let network = metadata_update(
    cache,
    HistoryCacheSlow(state.epoch, "session", cache_request),
  )
  assert_true(network.sequence > cache_request)
  let page : History = {
    session: native_document([]),
    messages: [],
    offset: Some(0),
    etag: Some("fresh"),
    generating: false,
    prediction: None,
  }
  let fresh = metadata_update(
    network,
    Loaded(state.epoch, "session", network.sequence, page),
  )
  let late = metadata_update(
    fresh,
    CachedHistoryLoaded(
      state.epoch,
      "session",
      cache_request,
      Some({ ..page, etag: Some("stale"), }),
    ),
  )
  assert_eq(late.conversations["session"].history_etag, Some("fresh"))
  assert_eq(late.sequence, fresh.sequence)
}

///|
test "a slow cache read survives an offline refresh and starts no second request" {
  let initial = progress_test_state()
  let start = metadata_update(initial, Open("session"))
  let epoch = start.epoch
  let request = start.conversations["session"].request
  let slow = Msg::HistoryCacheSlow(epoch, "session", request)
  let loading = metadata_update(start, slow)
  assert_true(loading.conversations["session"].history_reading)
  assert_eq(loading.sequence, request + 1)
  assert_true(metadata_update(loading, slow) == loading)
  let reply = Msg::CachedHistoryLoaded(
    epoch,
    "session",
    request,
    Some({
      session: native_document([]),
      messages: [],
      offset: Some(0),
      etag: Some("saved"),
      generating: false,
      prediction: None,
    }),
  )
  let failed = Msg::LoadFailed(epoch, "session", loading.sequence, Unreachable)
  for
    restored in [
      metadata_update(metadata_update(loading, failed), reply),
      metadata_update(metadata_update(loading, reply), failed),
    ] {
    let chat = restored.conversations["session"]
    assert_true(chat.history_cached && !chat.history_required && !chat.loading)
    assert_eq(chat.history_etag, Some("saved"))
    assert_eq(chat.history_cache_request, None)
    assert_eq(restored.sequence, loading.sequence)
  }
  let expired = metadata_update(
    metadata_update(loading, failed),
    CachedHistoryLoaded(epoch, "session", request, None),
  )
  let reopened = metadata_update(expired, Open("session"))
  assert_eq(
    reopened.conversations["session"].history_cache_request,
    Some(reopened.sequence),
  )
  assert_true(metadata_update(reopened, reply) == reopened)
  let switched = metadata_update(loading, AccountChanged(Some("other")))
  assert_true(metadata_update(switched, reply) == switched)
  let denied_reads : Array[Failure] = [Unauthorized, Http(403), Http(404)]
  for error in denied_reads {
    let denied = metadata_update(
      loading,
      LoadFailed(epoch, "session", loading.sequence, error),
    )
    assert_true(metadata_update(denied, reply) == denied)
  }
}

///|
test "legacy cached history remains readable but cannot validate omitted metadata" {
  let page : @protocol.CloudHistoryCachePage = @json.from_json({
    "session": native_document([]).to_json(),
    "messages": [],
    "offset": 3,
    "etag": "legacy",
  })
  guard cached_history(page) is Some(history) else {
    fail("legacy history should still load")
  }
  assert_eq(history.offset, Some(3))
  assert_eq(history.etag, None)
}

///|
test "switching Cloud history view fences delayed page reads and validators" {
  let initial = progress_test_state()
  let active = initial.replace("session", {
    ..initial.conversations["session"],
    request: 3,
    history_reading: true,
    history_cache_request: Some(2),
    history_older_request: Some((4, 0, 0)),
    history_turn_request: Some((5, 0)),
  })
  let (detail, _) = { ..active, sequence: 5, }.switch_history_view(
    Detail,
    Some("session"),
    0,
    Some("fixture"),
    _ => @cmd.none,
  )
  let stale : History = {
    session: native_document([]),
    messages: [],
    offset: Some(0),
    etag: Some("minimal"),
    generating: false,
    prediction: None,
  }
  let epoch = detail.epoch
  for
    msg in (
      [
        Loaded(epoch, "session", 3, stale),
        HistoryUnchanged(epoch, "session", 3, "minimal"),
        CachedHistoryLoaded(epoch, "session", 2, Some(stale)),
        OlderLoaded(epoch, "session", 4, stale),
        TurnLoaded(epoch, "session", 5, stale),
      ] : Array[Msg]) {
    assert_true(metadata_update(detail, msg) == detail)
  }
}
