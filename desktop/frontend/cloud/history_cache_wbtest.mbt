///|
fn slow_history_read() -> (State, Int32, Msg) {
  let start = metadata_update(history_test_state(), Open("session"))
  let epoch = start.epoch
  let request = start.conversations["session"].request
  let slow = Msg::HistoryCacheSlow(epoch, "session", request)
  let loading = metadata_update(start, slow)
  let reply = Msg::CachedHistoryLoaded(
    epoch,
    "session",
    request,
    Some(history_test_page(0)),
  )
  (loading, request, reply)
}

///|
test "a late persistent cache read cannot replace a fresh Cloud page" {
  let (loading, _, reply) = slow_history_read()
  let fresh = metadata_update(
    loading,
    Loaded(loading.epoch, "session", loading.sequence, history_test_page(1)),
  )
  assert_eq(fresh.conversations["session"].history_etag, Some("etag-1"))
  assert_true(metadata_update(fresh, reply) == fresh)
}

///|
test "a slow cache read survives an offline refresh and starts no second request" {
  let (loading, request, reply) = slow_history_read()
  let epoch = loading.epoch
  assert_true(loading.conversations["session"].history_reading)
  assert_eq(loading.sequence, request + 1)
  let slow = Msg::HistoryCacheSlow(epoch, "session", request)
  assert_true(metadata_update(loading, slow) == loading)
  let failed = Msg::LoadFailed(epoch, "session", loading.sequence, Unreachable)
  for
    restored in [
      metadata_update(metadata_update(loading, failed), reply),
      metadata_update(metadata_update(loading, reply), failed),
    ] {
    let chat = restored.conversations["session"]
    assert_true(chat.history_cached && !chat.history_required && !chat.loading)
    assert_eq(chat.history_etag, Some("etag-0"))
    assert_eq(chat.history_cache_request, None)
    assert_eq(restored.sequence, loading.sequence)
  }
}

///|
test "retry starts a fresh cache read even if the original bridge reply is still pending" {
  let (loading, request, reply) = slow_history_read()
  let failed = metadata_update(
    loading,
    LoadFailed(loading.epoch, "session", loading.sequence, Unreachable),
  )
  let expired = metadata_update(
    failed,
    CachedHistoryLoaded(loading.epoch, "session", request, None),
  )
  for state in [failed, expired] {
    let reopened = metadata_update(state, Open("session"))
    assert_eq(
      reopened.conversations["session"].history_cache_request,
      Some(reopened.sequence),
    )
    assert_true(metadata_update(reopened, reply) == reopened)
  }
}

///|
test "a disconnect from the previous stream cannot cancel a retry's refresh" {
  let (loading, _, _) = slow_history_read()
  let epoch = loading.epoch
  let failed = metadata_update(
    loading,
    LoadFailed(epoch, "session", loading.sequence, Unreachable),
  )
  let stream = StreamLease::new()
  let watching = metadata_update(failed, WatchOpened(epoch, "session", stream))
  let retry = metadata_update(watching, Open("session"))
  let ended = metadata_update(
    retry,
    WatchEnded(epoch, "session", stream, Some(Unreachable)),
  )
  let slow = Msg::HistoryCacheSlow(epoch, "session", retry.sequence)
  let refreshing = metadata_update(ended, slow)
  assert_true(refreshing.conversations["session"].history_reading)
  assert_eq(refreshing.sequence, retry.sequence + 1)
  assert_true(metadata_update(refreshing, slow) == refreshing)
  let loaded = metadata_update(
    refreshing,
    Loaded(epoch, "session", refreshing.sequence, history_test_page(1)),
  )
  assert_eq(loaded.conversations["session"].history_etag, Some("etag-1"))
}

///|
test "losing the event stream before its baseline preserves a pending history refresh" {
  let (loading, _, reply) = slow_history_read()
  let cached = metadata_update(loading, reply)
  let epoch = cached.epoch
  let fresh = Msg::Loaded(
    epoch,
    "session",
    loading.sequence,
    history_test_page(1),
  )
  for
    error in (
      [Unreachable, Http(503), Malformed, Http(400), Unauthorized, Http(403)] :
      Array[Failure]) {
    let (watching, stream) = watch_fixture(cached)
    let ended = metadata_update(
      watching,
      WatchEnded(epoch, "session", stream, Some(error)),
    )
    let result = metadata_update(ended, fresh)
    if error is (Unauthorized | Http(403)) {
      assert_true(result == ended)
    } else {
      let chat = result.conversations["session"]
      assert_eq(chat.history_etag, Some("etag-1"))
      assert_false(chat.history_reading)
      if error is (Malformed | Http(400)) {
        assert_true(chat.watch_status is Disconnected)
        assert_true(chat.notice is Some(Failure(reason)) && reason == error)
        assert_false(result.can_send("session"))
      } else {
        assert_true(chat.watch_status is Reconnecting)
      }
    }
  }
}

///|
test "account changes and denied history requests invalidate a late cache reply" {
  let (loading, _, reply) = slow_history_read()
  let epoch = loading.epoch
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
test "a denied event stream invalidates a pending cache read after an offline refresh" {
  let (loading, _, reply) = slow_history_read()
  let epoch = loading.epoch
  let offline = metadata_update(
    loading,
    LoadFailed(epoch, "session", loading.sequence, Unreachable),
  )
  let errors : Array[Failure] = [
    Http(403),
    Unauthorized,
    Http(404),
    Unreachable,
  ]
  for error in errors {
    let stream = StreamLease::new()
    let watching = metadata_update(
      offline,
      WatchOpened(epoch, "session", stream),
    )
    let ended = metadata_update(
      watching,
      WatchEnded(epoch, "session", stream, Some(error)),
    )
    let late = metadata_update(ended, reply)
    if error is Unreachable {
      assert_true(late.conversations["session"].history_cached)
    } else {
      assert_true(late == ended)
    }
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

///|
test "a reconnect snapshot replaces a stalled history refresh from before the first baseline" {
  let (loading, _, reply) = slow_history_read()
  let epoch = loading.epoch
  let old = loading.sequence
  for
    (error, revisit) in [
      (Failure::Unreachable, false),
      (Unreachable, true),
      (Malformed, true),
      (Http(400), true),
    ] {
    let (watching, stream) = watch_fixture(metadata_update(loading, reply))
    let ended = metadata_update(
      watching,
      WatchEnded(epoch, "session", stream, Some(error)),
    )
    let resumed = if revisit {
      metadata_update(ended, Open("session"))
    } else {
      ended
    }
    let (reopened, current) = watch_fixture(resumed)
    let baseline = watch_snapshot(reopened, current, None, 1, {
      ..controls_fixture().conversations["session"].control.unwrap(),
      active_task_id: None,
      status: Idle,
    })
    let request = baseline.conversations["session"].request
    assert_true(request > old)
    assert_false(baseline.can_send("session"))
    let stale = Msg::Loaded(epoch, "session", old, history_test_page(1))
    assert_true(metadata_update(baseline, stale) == baseline)
    assert_true(
      metadata_update(baseline, LoadFailed(epoch, "session", old, Http(403))) ==
      baseline,
    )
    let fresh = metadata_update(
      baseline,
      Loaded(epoch, "session", request, history_test_page(2)),
    )
    assert_true(fresh.can_send("session"))
    assert_eq(fresh.conversations["session"].history_etag, Some("etag-2"))
    assert_true(metadata_update(fresh, stale) == fresh)
  }
}
