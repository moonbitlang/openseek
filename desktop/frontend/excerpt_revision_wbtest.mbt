///|
fn test_cloud_history(
  task_id : String,
  seq : Int32,
  content : String,
  etag : String?,
  generating~ : Bool = false,
) -> @cloud.History {
  {
    prediction: None,
    session: {
      version: None,
      id: None,
      system_prompt: None,
      events: Some([
        {
          sequence: seq,
          ts: Some(seq.to_double() * 100.0),
          item: @protocol.Assistant({
            content,
            reasoning_content: None,
            tool_calls: None,
            is_replay: None,
          }),
        },
      ]),
    },
    etag,
    offset: None,
    messages: [
      {
        task_id,
        kind: "assistant_message",
        data: { "content": Json(content) },
        engine_sequence: Some(seq),
        created_at: seq.to_double() * 100.0,
      },
      {
        task_id,
        kind: "task_finished",
        data: { "status": "completed" },
        engine_sequence: None,
        created_at: seq.to_double() * 100.0 + 1.0,
      },
    ],
    generating,
  }
}

///|
test "BridgeReady reconnect bumps Host excerpt_revision only for idle sessions on reconnected channel" {
  let dispatch = test_dispatch()
  let base = test_model()
  let local_owner = @interop.Host({
    channel: Local,
    session: base.active_session,
  })
  let busy_local = {
    ..empty_conversation(
      Local,
      "busy-local-session",
      @interop.ChannelId::Local.test_project(),
    ),
    run: Open(run_id="run-live", stage=Opened),
  }
  let busy_owner = @interop.Host({
    channel: Local,
    session: "busy-local-session",
  })
  let remote_channel = @interop.ChannelId::Remote("remote-dev")
  let remote_conv = empty_conversation(
    remote_channel,
    "remote-session",
    remote_channel.test_project(),
  )
  let remote_owner = @interop.Host({
    channel: remote_channel,
    session: "remote-session",
  })
  let model = {
    ..base,
    conversations: [..base.conversations, busy_local, remote_conv],
  }
  assert_eq(model.excerpt_revision(local_owner), 0)
  assert_eq(model.excerpt_revision(busy_owner), 0)
  assert_eq(model.excerpt_revision(remote_owner), 0)
  let (_, reconnected) = update_dev(dispatch, BridgeReady, model)
  // Idle session on reconnected channel bumps once; active Open run waits for RunsSettled; other channel untouched.
  assert_eq(reconnected.excerpt_revision(local_owner), 1)
  assert_eq(reconnected.excerpt_revision(busy_owner), 0)
  assert_eq(reconnected.excerpt_revision(remote_owner), 0)
  // When RunsSettled proves `run-live` finished while away, `busy_owner` bumps once (not twice).
  let (_, settled) = update_dev(
    dispatch,
    RunsSettled(live=[], frontier=[
      {
        session: "busy-local-session",
        state: SnapshotOpen(run_id="run-live"),
        initial_ids: [],
      },
    ]),
    reconnected,
  )
  assert_eq(settled.excerpt_revision(busy_owner), 1)
  // A late Finished(run_id="run-live") arriving after RunsSettled must NOT double-bump.
  let (_, after_late_finish) = update_dev(
    dispatch,
    Finished(run_id="run-live", status="finished", answer=Some("done")),
    settled,
  )
  assert_eq(after_late_finish.excerpt_revision(busy_owner), 1)
  // A Starting run is skipped by BridgeReady and settled cleanly in RunsSettled.
  let starting_conv = {
    ..empty_conversation(
      Local,
      "starting-session",
      @interop.ChannelId::Local.test_project(),
    ),
    run: Starting(submission_id="sub-1"),
    pending_prompt: Some({
      submission_id: "sub-1",
      draft: "run",
      mentions: [],
      images: [],
      pdf_manual_edits: [],
    }),
  }
  let starting_owner = @interop.Host({
    channel: Local,
    session: "starting-session",
  })
  let with_starting = {
    ..base,
    conversations: [..base.conversations, starting_conv],
  }
  let (_, after_br_starting) = update_dev(dispatch, BridgeReady, with_starting)
  assert_eq(after_br_starting.excerpt_revision(starting_owner), 0)
  let (_, after_rs_starting) = update_dev(
    dispatch,
    RunsSettled(live=[], frontier=[
      {
        session: "starting-session",
        state: SnapshotStarting(submission_id="sub-1"),
        initial_ids: [],
      },
    ]),
    after_br_starting,
  )
  assert_eq(after_rs_starting.excerpt_revision(starting_owner), 1)
  // Host CancelNotOpen bumps once and stays idempotent across subsequent Finished & RunsSettled(SnapshotIdle),
  // AND an Error between RunsSettled and late Finished does NOT double-bump!
  let cancel_conv = {
    ..empty_conversation(
      Local,
      "cancel-session",
      @interop.ChannelId::Local.test_project(),
    ),
    run: Open(run_id="run-cancel", stage=Cancelling),
  }
  let cancel_owner = @interop.Host({
    channel: Local,
    session: "cancel-session",
  })
  let with_cancel = {
    ..base,
    conversations: [..base.conversations, cancel_conv],
  }
  let (_, after_cancel) = update_dev(
    dispatch,
    CancelNotOpen(run_id="run-cancel"),
    with_cancel,
  )
  assert_eq(after_cancel.excerpt_revision(cancel_owner), 1)
  let (_, after_cancel_finish) = update_dev(
    dispatch,
    Finished(run_id="run-cancel", status="finished", answer=Some("done")),
    after_cancel,
  )
  assert_eq(after_cancel_finish.excerpt_revision(cancel_owner), 1)
  // Error arriving between RunsSettled and late Finished does not defeat run_id dedup.
  let (_, after_err) = update_dev(
    dispatch,
    Error(
      run_id=Some("run-live"),
      message="err",
      exit_code=Some(1),
      diagnostics=None,
    ),
    settled,
  )
  let (_, after_err_finish) = update_dev(
    dispatch,
    Finished(run_id="run-live", status="failed", answer=None),
    after_err,
  )
  assert_eq(after_err_finish.excerpt_revision(busy_owner), 1)
  // Live Finished preserves `excerpt_bumped_run` across its trailing transcript reload so
  // `Finished -> Error -> replayed Finished` never double-bumps.
  let live_conv = {
    ..empty_conversation(
      Local,
      "live-finish-session",
      @interop.ChannelId::Local.test_project(),
    ),
    sync: Synced,
    run: Open(run_id="run-fresh", stage=Opened),
  }
  let live_owner = @interop.Host({
    channel: Local,
    session: "live-finish-session",
  })
  let with_live = { ..base, conversations: [..base.conversations, live_conv], }
  let (_, after_live_fin) = update_dev(
    dispatch,
    Finished(run_id="run-fresh", status="failed", answer=None),
    with_live,
  )
  assert_eq(after_live_fin.excerpt_revision(live_owner), 1)
  assert_eq(
    after_live_fin.find_conversation(Local, "live-finish-session").unwrap().excerpt_bumped_run,
    Some("run-fresh"),
  )
  let (_, after_live_err) = update_dev(
    dispatch,
    Error(
      run_id=Some("run-fresh"),
      message="exit 1",
      exit_code=Some(1),
      diagnostics=None,
    ),
    after_live_fin,
  )
  let (_, after_live_replay) = update_dev(
    dispatch,
    Finished(run_id="run-fresh", status="failed", answer=None),
    after_live_err,
  )
  assert_eq(after_live_replay.excerpt_revision(live_owner), 1)
  // Non-accepted StartResponded closes an active Starting run and bumps once (idempotent with Finished).
  let (_, after_start_fail) = update_dev(
    dispatch,
    StartResponded(
      session="starting-session",
      submission_id="sub-1",
      run_id="run-start-fail",
      status="failed",
      exit_code=1,
    ),
    with_starting,
  )
  assert_eq(after_start_fail.excerpt_revision(starting_owner), 1)
  let (_, after_start_fail_fin) = update_dev(
    dispatch,
    Finished(run_id="run-start-fail", status="failed", answer=None),
    after_start_fail,
  )
  assert_eq(after_start_fail_fin.excerpt_revision(starting_owner), 1)
}

///|
test "Cloud watermark tracks initial open, CachedHistoryLoaded, view switches, live settlement, and reconnect without double-bumps" {
  let dispatch = test_dispatch()
  let cloud_owner = @interop.Cloud(account="fixture-user", session="cloud-a")

  // 1. Fresh initial Cloud open (cache miss) with a completed turn (`task_finished`) -> 0 bumps on first Loaded.
  let cold_state = {
    ..@cloud.State::empty(),
    user_id: Some("fixture-user"),
    epoch: 3,
    sessions: [
      {
        id: "cloud-a",
        title: Some("Cloud conversation"),
        updated_at: Some(100),
        location: Known(Standalone),
        github_resource: None,
        pull_requests: [],
        generating: false,
        scheduled: false,
        archived: false,
        approval: "ask",
        model: @deepseek.V4Flash,
        thinking: @protocol.ThinkingHigh,
      },
    ],
  }
  let cold_model = {
    ..test_model(),
    cloud: cold_state,
    account: Some({
      token: "ts_fixture",
      user: { user_id: "fixture-user", login: "octocat", avatar_url: "", },
    }),
    is_desktop: true,
  }.with_host_endpoint(deepseek_key_saved=false)
  let (_, opened_min) = update(
    dispatch,
    OpenCloudConversation(account="fixture-user", session="cloud-a"),
    cold_model,
  )
  let min_init_req = opened_min.cloud.conversations.get("cloud-a").unwrap().request
  let (_, base) = update(
    dispatch,
    CloudAction(
      @cloud.Loaded(
        3,
        "cloud-a",
        min_init_req,
        test_cloud_history(
          "finished-task",
          1,
          "Cloud answer",
          Some("etag-min-1"),
        ),
      ),
    ),
    opened_min,
  )
  let base = base.with_cloud_baseline("cloud-a")
  assert_eq(base.excerpt_revision(cloud_owner), 0)

  // 2. Real Minimal <-> Detailed view toggle (first switch + return switch with `other_history`) -> 0 bumps!
  let (_, to_detail) = update(dispatch, MinimalTranscriptChanged(false), base)
  assert_eq(to_detail.excerpt_revision(cloud_owner), 0)
  // Simulate persistent cache hydration on first Detailed view switch (`CachedHistoryLoaded`) + network `Loaded`.
  let detail_conv = to_detail.cloud.conversations.get("cloud-a").unwrap()
  let after_cache_detail = match detail_conv.history_cache_request {
    Some(cache_req) => {
      let (_, m) = update(
        dispatch,
        CloudAction(
          @cloud.CachedHistoryLoaded(
            to_detail.cloud.epoch,
            "cloud-a",
            cache_req,
            Some(
              test_cloud_history(
                "older-cached-task",
                1,
                "Old disk cache",
                Some("etag-old-disk"),
              ),
            ),
          ),
        ),
        to_detail,
      )
      m
    }
    None => to_detail
  }
  assert_eq(after_cache_detail.excerpt_revision(cloud_owner), 0)
  let detail_req = after_cache_detail.cloud.conversations
    .get("cloud-a")
    .unwrap().request
  let (_, detail_loaded) = update(
    dispatch,
    CloudAction(
      @cloud.Loaded(
        after_cache_detail.cloud.epoch,
        "cloud-a",
        detail_req,
        test_cloud_history(
          "finished-task",
          3,
          "Cloud answer detailed",
          Some("etag-detail-1"),
        ),
      ),
    ),
    after_cache_detail,
  )
  assert_eq(detail_loaded.excerpt_revision(cloud_owner), 0)

  // 3. Live Turn 2 settlement (`generating: true -> false`) followed by stale mid-turn GET #1,
  //    settled GET #2, AND `history_refresh_after_read` GET #3 -> EXACTLY 1 bump total!
  let running_convs = detail_loaded.cloud.conversations.copy()
  running_convs["cloud-a"] = {
    ..running_convs["cloud-a"],
    generating: true,
    task: Some("task-2"),
  }
  let running = {
    ..detail_loaded,
    cloud: { ..detail_loaded.cloud, conversations: running_convs, },
  }
  // Drive settlement via StreamEvent(task_finished) transitioning `generating: true -> false`.
  let (_, settled_live) = update(
    dispatch,
    CloudAction(
      @cloud.StreamEvent(
        running.cloud.epoch,
        "cloud-a",
        running.cloud.conversations.get("cloud-a").unwrap().request,
        {
          session_id: "cloud-a",
          task_id: "task-2",
          seq: 10,
          kind: "task_finished",
          data: { "status": "completed" },
        },
      ),
    ),
    running,
  )
  assert_eq(settled_live.excerpt_revision(cloud_owner), 1)
  // Follow-up GET #1 arrives stale (still only Turn 1 `finished-task`): 0 extra bumps!
  let req_t2 = settled_live.cloud.conversations.get("cloud-a").unwrap().request
  let (_, after_stale_get) = update(
    dispatch,
    CloudAction(
      @cloud.Loaded(
        settled_live.cloud.epoch,
        "cloud-a",
        req_t2,
        test_cloud_history(
          "finished-task",
          3,
          "Cloud answer detailed",
          Some("etag-mid-turn"),
        ),
      ),
    ),
    settled_live,
  )
  assert_eq(after_stale_get.excerpt_revision(cloud_owner), 1)
  // Follow-up GET #2 arrives with `task-2`: transitions to Synced(`task-2`), 0 extra bumps!
  let req_t2_b = after_stale_get.cloud.conversations.get("cloud-a").unwrap().request
  let (_, after_t2_get) = update(
    dispatch,
    CloudAction(
      @cloud.Loaded(
        after_stale_get.cloud.epoch,
        "cloud-a",
        req_t2_b,
        test_cloud_history(
          "task-2",
          10,
          "Turn 2 finished",
          Some("etag-task-2-a"),
        ),
      ),
    ),
    after_stale_get,
  )
  assert_eq(after_t2_get.excerpt_revision(cloud_owner), 1)
  // Follow-up GET #3 (e.g. `history_refresh_after_read`) with same `task-2` and changed etag -> 0 extra bumps!
  let req_t2_c = after_t2_get.cloud.conversations.get("cloud-a").unwrap().request
  let (_, after_t2_followup) = update(
    dispatch,
    CloudAction(
      @cloud.Loaded(
        after_t2_get.cloud.epoch,
        "cloud-a",
        req_t2_c,
        test_cloud_history(
          "task-2",
          11,
          "Turn 2 finished",
          Some("etag-task-2-b"),
        ),
      ),
    ),
    after_t2_get,
  )
  assert_eq(after_t2_followup.excerpt_revision(cloud_owner), 1)

  // 4. Return switch `Detailed -> Minimal` restores stale `other_history(Turn 1)` and loads `Minimal(task-2)` -> 0 bumps!
  let (_, back_to_minimal) = update(
    dispatch,
    MinimalTranscriptChanged(true),
    after_t2_followup,
  )
  let min_req = back_to_minimal.cloud.conversations.get("cloud-a").unwrap().request
  let (_, minimal_loaded) = update(
    dispatch,
    CloudAction(
      @cloud.Loaded(
        back_to_minimal.cloud.epoch,
        "cloud-a",
        min_req,
        test_cloud_history(
          "task-2",
          10,
          "Turn 2 finished minimal",
          Some("etag-min-2"),
        ),
      ),
    ),
    back_to_minimal,
  )
  assert_eq(minimal_loaded.excerpt_revision(cloud_owner), 1)

  // 5. Offline Turn 3 (`task-3`) completed while away, even if stale `task_finished` remained in `events` -> BUMPS ONCE!
  let stale_event_convs = minimal_loaded.cloud.conversations.copy()
  stale_event_convs["cloud-a"] = {
    ..stale_event_convs["cloud-a"],
    events: [
      {
        session_id: "cloud-a",
        task_id: "stale-old-task",
        seq: 2,
        kind: "task_finished",
        data: { "status": "completed" },
      },
    ],
  }
  let with_stale_event = {
    ..minimal_loaded,
    cloud: { ..minimal_loaded.cloud, conversations: stale_event_convs, },
  }
  let req_t3 = with_stale_event.cloud.conversations.get("cloud-a").unwrap().request
  let (_, after_offline_t3) = update(
    dispatch,
    CloudAction(
      @cloud.Loaded(
        with_stale_event.cloud.epoch,
        "cloud-a",
        req_t3,
        test_cloud_history(
          "task-3",
          20,
          "Turn 3 finished offline",
          Some("etag-task-3"),
        ),
      ),
    ),
    with_stale_event,
  )
  assert_eq(after_offline_t3.excerpt_revision(cloud_owner), 2)

  // 6. Stale out-of-order Loaded (`request != current`) -> 0 bumps.
  let (_, after_stale_req) = update(
    dispatch,
    CloudAction(
      @cloud.Loaded(
        after_offline_t3.cloud.epoch,
        "cloud-a",
        req_t3 - 1,
        test_cloud_history("task-99", 99, "Stale", Some("etag-99")),
      ),
    ),
    after_offline_t3,
  )
  assert_eq(after_stale_req.excerpt_revision(cloud_owner), 2)

  // 7. ArtifactsChanged helper checks session match & advancing seq.
  assert_true(
    cloud_artifacts_event_bumps_excerpt("cloud-a", Some(5), Some(6), "cloud-a"),
  )
  assert_false(
    cloud_artifacts_event_bumps_excerpt(
      "cloud-a",
      Some(5),
      Some(6),
      "other-session",
    ),
  )
  assert_false(
    cloud_artifacts_event_bumps_excerpt("cloud-a", Some(6), Some(6), "cloud-a"),
  )
}

///|
test "Cold open from stale IndexedDB cache bumps once when fresh network Loaded brings a newer turn" {
  let dispatch = test_dispatch()
  let cloud_owner = @interop.Cloud(account="fixture-user", session="cloud-a")
  let state = {
    ..@cloud.State::empty(),
    user_id: Some("fixture-user"),
    epoch: 3,
    sessions: [
      {
        id: "cloud-a",
        title: Some("Cloud conversation"),
        updated_at: Some(100),
        location: Known(Standalone),
        github_resource: None,
        pull_requests: [],
        generating: false,
        scheduled: false,
        archived: false,
        approval: "ask",
        model: @deepseek.V4Flash,
        thinking: @protocol.ThinkingHigh,
      },
    ],
  }
  let cold = {
    ..test_model(),
    cloud: state,
    account: Some({
      token: "ts_fixture",
      user: { user_id: "fixture-user", login: "octocat", avatar_url: "", },
    }),
    is_desktop: true,
  }.with_host_endpoint(deepseek_key_saved=false)
  let (_, opened) = update(
    dispatch,
    OpenCloudConversation(account="fixture-user", session="cloud-a"),
    cold,
  )
  let cache_req = opened.cloud.conversations.get("cloud-a").unwrap().history_cache_request.unwrap()
  // Stale IndexedDB cache hydrates Turn 1 -> sets watermark, 0 bumps.
  let (_, cached) = update(
    dispatch,
    CloudAction(
      @cloud.CachedHistoryLoaded(
        3,
        "cloud-a",
        cache_req,
        Some(test_cloud_history("task-1", 1, "Cached Turn 1", Some("etag-1"))),
      ),
    ),
    opened,
  )
  assert_eq(cached.excerpt_revision(cloud_owner), 0)
  // Fresh network Loaded returns Turn 2 -> bumps once!
  let net_req = cached.cloud.conversations.get("cloud-a").unwrap().request
  let (_, refreshed) = update(
    dispatch,
    CloudAction(
      @cloud.Loaded(
        3,
        "cloud-a",
        net_req,
        test_cloud_history("task-2", 5, "Fresh Turn 2", Some("etag-2")),
      ),
    ),
    cached,
  )
  assert_eq(refreshed.excerpt_revision(cloud_owner), 1)
}

///|
test "Cloud watermark handles cross-tab 304 view switch, mid-turn cache completion, cold generating open, and unknown-task settlement" {
  let dispatch = test_dispatch()
  let cloud_owner = @interop.Cloud(account="fixture-user", session="cloud-a")

  // A. Cross-tab Minimal -> Detail toggle with newer disk cache (`t2`) confirmed by 304 HistoryUnchanged -> bumps once!
  let base = integrated_cloud_model()
  assert_eq(base.excerpt_revision(cloud_owner), 0)
  let (_, to_detail) = update(dispatch, MinimalTranscriptChanged(false), base)
  let cache_req = to_detail.cloud.conversations.get("cloud-a").unwrap().history_cache_request.unwrap()
  let (_, hydrated_newer) = update(
    dispatch,
    CloudAction(
      @cloud.CachedHistoryLoaded(
        to_detail.cloud.epoch,
        "cloud-a",
        cache_req,
        Some(
          test_cloud_history("task-tab2", 8, "Tab 2 turn", Some("etag-tab2")),
        ),
      ),
    ),
    to_detail,
  )
  assert_eq(hydrated_newer.excerpt_revision(cloud_owner), 0)
  let req_304 = hydrated_newer.cloud.conversations.get("cloud-a").unwrap().request
  let (_, after_304) = update(
    dispatch,
    CloudAction(
      @cloud.HistoryUnchanged(
        hydrated_newer.cloud.epoch,
        "cloud-a",
        req_304,
        "detail",
      ),
    ),
    hydrated_newer,
  )
  assert_eq(after_304.excerpt_revision(cloud_owner), 1)

  // B. Cold open from mid-turn cached page (`t1` WITHOUT `task_finished`) -> 304 stays 0, network Loaded WITH `task_finished` bumps once!
  let cold_state = {
    ..@cloud.State::empty(),
    user_id: Some("fixture-user"),
    epoch: 3,
    sessions: [
      {
        id: "cloud-a",
        title: Some("Cloud conversation"),
        updated_at: Some(100),
        location: Known(Standalone),
        github_resource: None,
        pull_requests: [],
        generating: false,
        scheduled: false,
        archived: false,
        approval: "ask",
        model: @deepseek.V4Flash,
        thinking: @protocol.ThinkingHigh,
      },
    ],
  }
  let cold = {
    ..test_model(),
    cloud: cold_state,
    account: Some({
      token: "ts_fixture",
      user: { user_id: "fixture-user", login: "octocat", avatar_url: "", },
    }),
    is_desktop: true,
  }.with_host_endpoint(deepseek_key_saved=false)
  let (_, opened) = update(
    dispatch,
    OpenCloudConversation(account="fixture-user", session="cloud-a"),
    cold,
  )
  let mid_turn_cache : @cloud.History = {
    prediction: None,
    session: {
      version: None,
      id: None,
      system_prompt: None,
      events: Some([
        {
          sequence: 2,
          ts: Some(200.0),
          item: @protocol.Assistant({
            content: "Step 1",
            reasoning_content: None,
            tool_calls: None,
            is_replay: None,
          }),
        },
      ]),
    },
    etag: Some("etag-mid"),
    offset: None,
    messages: [
      {
        task_id: "task-1",
        kind: "assistant_message",
        data: { "content": "Step 1" },
        engine_sequence: Some(2),
        created_at: 200.0,
      },
    ],
    generating: false,
  }
  let c_req = opened.cloud.conversations.get("cloud-a").unwrap().history_cache_request.unwrap()
  let (_, mid_cached) = update(
    dispatch,
    CloudAction(
      @cloud.CachedHistoryLoaded(3, "cloud-a", c_req, Some(mid_turn_cache)),
    ),
    opened,
  )
  assert_eq(mid_cached.excerpt_revision(cloud_owner), 0)
  // Unchanged 304 on the mid-turn cached page stays at 0 bumps.
  let m_req = mid_cached.cloud.conversations.get("cloud-a").unwrap().request
  let (_, after_mid_304) = update(
    dispatch,
    CloudAction(@cloud.HistoryUnchanged(3, "cloud-a", m_req, "minimal")),
    mid_cached,
  )
  assert_eq(after_mid_304.excerpt_revision(cloud_owner), 0)
  // Now `task-1` finishes on the server and returns full Loaded WITH `task_finished` -> bumps once!
  let (_, after_mid_done) = update(
    dispatch,
    CloudAction(
      @cloud.Loaded(
        3,
        "cloud-a",
        m_req,
        test_cloud_history("task-1", 10, "Step 2 done", Some("etag-done")),
      ),
    ),
    mid_cached,
  )
  assert_eq(after_mid_done.excerpt_revision(cloud_owner), 1)

  // C. Cold cache-miss open while `task-2` is already generating (`task-1` in history) ->
  //    `task_finished(task-2)` + stale mid-turn GET(`task-1`) + settled GET(`task-2`) -> EXACTLY 1 bump total!
  let (_, opened_gen) = update(
    dispatch,
    OpenCloudConversation(account="fixture-user", session="cloud-a"),
    cold,
  )
  let g_req = opened_gen.cloud.conversations.get("cloud-a").unwrap().request
  let (_, loaded_gen) = update(
    dispatch,
    CloudAction(
      @cloud.Loaded(
        3,
        "cloud-a",
        g_req,
        test_cloud_history(
          "task-1",
          3,
          "Old turn 1",
          Some("etag-t1"),
          generating=true,
        ),
      ),
    ),
    opened_gen,
  )
  assert_eq(loaded_gen.excerpt_revision(cloud_owner), 0)
  let g_req2 = loaded_gen.cloud.conversations.get("cloud-a").unwrap().request
  let (_, gen_settled) = update(
    dispatch,
    CloudAction(
      @cloud.StreamEvent(3, "cloud-a", g_req2, {
        session_id: "cloud-a",
        task_id: "task-2",
        seq: 12,
        kind: "task_finished",
        data: { "status": "completed" },
      }),
    ),
    loaded_gen,
  )
  assert_eq(gen_settled.excerpt_revision(cloud_owner), 1)
  // Stale mid-turn GET returning `task-1` -> 0 extra bumps!
  let g_req3 = gen_settled.cloud.conversations.get("cloud-a").unwrap().request
  let (_, gen_stale_get) = update(
    dispatch,
    CloudAction(
      @cloud.Loaded(
        3,
        "cloud-a",
        g_req3,
        test_cloud_history("task-1", 3, "Old turn 1", Some("etag-t1")),
      ),
    ),
    gen_settled,
  )
  assert_eq(gen_stale_get.excerpt_revision(cloud_owner), 1)
  // Settled GET returning `task-2` -> 0 extra bumps!
  let g_req4 = gen_stale_get.cloud.conversations.get("cloud-a").unwrap().request
  let (_, gen_final_get) = update(
    dispatch,
    CloudAction(
      @cloud.Loaded(
        3,
        "cloud-a",
        g_req4,
        test_cloud_history("task-2", 12, "Turn 2 done", Some("etag-t2")),
      ),
    ),
    gen_stale_get,
  )
  assert_eq(gen_final_get.excerpt_revision(cloud_owner), 1)

  // D. Unknown-task settlement (`conv.task == None` while generating=true, e.g. archive fence) ->
  //    `absorb_request` absorbs follow-up `Loaded(task-2)` without double-bumping!
  let arch_convs = loaded_gen.cloud.conversations.copy()
  arch_convs["cloud-a"] = { ..arch_convs["cloud-a"], task: None, }
  let arch_ready = {
    ..loaded_gen,
    cloud: { ..loaded_gen.cloud, conversations: arch_convs, list_request: 7, },
  }
  let (_, after_arch) = update(
    dispatch,
    CloudAction(
      @cloud.Listed(
        3,
        7,
        [
          {
            id: "cloud-a",
            title: Some("Cloud conversation"),
            updated_at: Some(200),
            location: Known(Standalone),
            github_resource: None,
            pull_requests: [],
            generating: false,
            scheduled: false,
            archived: true,
            approval: "ask",
            model: @deepseek.V4Flash,
            thinking: @protocol.ThinkingHigh,
          },
        ],
        etag=None,
        projects=[],
        allow_shell=Some(false),
        at_ms=0.0,
      ),
    ),
    arch_ready,
  )
  assert_eq(after_arch.excerpt_revision(cloud_owner), 1)
  // Follow-up Loaded with `task-2` is absorbed (0 duplicate bumps).
  let a_req = after_arch.cloud.conversations.get("cloud-a").unwrap().request
  let (_, after_arch_load) = update(
    dispatch,
    CloudAction(
      @cloud.Loaded(
        3,
        "cloud-a",
        a_req,
        test_cloud_history("task-2", 15, "Archived turn 2", Some("etag-arch-2")),
      ),
    ),
    after_arch,
  )
  assert_eq(after_arch_load.excerpt_revision(cloud_owner), 1)
  // Subsequent Turn 3 (`task-3`) after `absorb_request` was cleared MUST NOT be swallowed -> bumps to 2!
  let a_req3 = after_arch_load.cloud.conversations.get("cloud-a").unwrap().request
  let (_, after_arch_t3) = update(
    dispatch,
    CloudAction(
      @cloud.Loaded(
        3,
        "cloud-a",
        a_req3,
        test_cloud_history("task-3", 25, "Turn 3", Some("etag-arch-3")),
      ),
    ),
    after_arch_load,
  )
  assert_eq(after_arch_t3.excerpt_revision(cloud_owner), 2)
  // Chained `history_refresh_after_read` GET after `req` ALREADY absorbed `task-2` MUST NOT swallow `task-3`!
  let chained_convs = after_arch.cloud.conversations.copy()
  chained_convs["cloud-a"] = {
    ..chained_convs["cloud-a"],
    history_refresh_after_read: true,
  }
  let (_, after_chained_t2) = update(
    dispatch,
    CloudAction(
      @cloud.Loaded(
        3,
        "cloud-a",
        a_req,
        test_cloud_history("task-2", 15, "Archived turn 2", Some("etag-ch-2")),
      ),
    ),
    {
      ..after_arch,
      cloud: { ..after_arch.cloud, conversations: chained_convs, },
    },
  )
  assert_eq(after_chained_t2.excerpt_revision(cloud_owner), 1)
  let chained_req = after_chained_t2.cloud.conversations.get("cloud-a").unwrap().request
  assert_true(chained_req > a_req)
  let (_, after_chained_t3) = update(
    dispatch,
    CloudAction(
      @cloud.Loaded(
        3,
        "cloud-a",
        chained_req,
        test_cloud_history("task-3", 26, "Turn 3 chained", Some("etag-ch-3")),
      ),
    ),
    after_chained_t2,
  )
  assert_eq(after_chained_t3.excerpt_revision(cloud_owner), 2)
  // Explicit `StreamEvent(task_finished(task-2))` arriving AFTER HTTP `Loaded` already persisted
  // `task_finished(task-2)` must NOT arm `absorb_request` or swallow a subsequent Turn 3!
  let beat_sse_convs = loaded_gen.cloud.conversations.copy()
  beat_sse_convs["cloud-a"] = {
    ..beat_sse_convs["cloud-a"],
    task: Some("task-2"),
    records: test_cloud_history("task-2", 14, "Turn 2 via HTTP", Some("etag-2")).messages,
  }
  let beat_sse_model = {
    ..loaded_gen,
    cloud: { ..loaded_gen.cloud, conversations: beat_sse_convs, },
  }
  let bs_req = beat_sse_model.cloud.conversations.get("cloud-a").unwrap().request
  let (_, after_beat_sse) = update(
    dispatch,
    CloudAction(
      @cloud.StreamEvent(3, "cloud-a", bs_req, {
        session_id: "cloud-a",
        task_id: "task-2",
        seq: 14,
        kind: "task_finished",
        data: { "status": "completed" },
      }),
    ),
    beat_sse_model,
  )
  assert_eq(after_beat_sse.excerpt_revision(cloud_owner), 1)
  let bs_req2 = after_beat_sse.cloud.conversations.get("cloud-a").unwrap().request
  let (_, after_beat_sse_t3) = update(
    dispatch,
    CloudAction(
      @cloud.Loaded(
        3,
        "cloud-a",
        bs_req2,
        test_cloud_history("task-3", 27, "Fast Turn 3", Some("etag-bs-3")),
      ),
    ),
    after_beat_sse,
  )
  assert_eq(after_beat_sse_t3.excerpt_revision(cloud_owner), 2)

  // E. Stale finished `after_conv.task == Some("task-1")` during `fence_archived_history`
  //    must NOT poison `settled_known` -> still absorbs follow-up `Loaded(task-2)` (0 double-bump)!
  let stale_task_convs = loaded_gen.cloud.conversations.copy()
  stale_task_convs["cloud-a"] = {
    ..stale_task_convs["cloud-a"],
    task: Some("task-1"),
  }
  let (_, after_stale_arch) = update(
    dispatch,
    CloudAction(
      @cloud.Listed(
        3,
        7,
        [
          {
            id: "cloud-a",
            title: Some("Cloud conversation"),
            updated_at: Some(200),
            location: Known(Standalone),
            github_resource: None,
            pull_requests: [],
            generating: false,
            scheduled: false,
            archived: true,
            approval: "ask",
            model: @deepseek.V4Flash,
            thinking: @protocol.ThinkingHigh,
          },
        ],
        etag=None,
        projects=[],
        allow_shell=Some(false),
        at_ms=0.0,
      ),
    ),
    {
      ..loaded_gen,
      cloud: {
        ..loaded_gen.cloud,
        conversations: stale_task_convs,
        list_request: 7,
      },
    },
  )
  assert_eq(after_stale_arch.excerpt_revision(cloud_owner), 1)
  let sa_req = after_stale_arch.cloud.conversations.get("cloud-a").unwrap().request
  let (_, after_stale_arch_load) = update(
    dispatch,
    CloudAction(
      @cloud.Loaded(
        3,
        "cloud-a",
        sa_req,
        test_cloud_history("task-2", 16, "Turn 2", Some("etag-sa-2")),
      ),
    ),
    after_stale_arch,
  )
  assert_eq(after_stale_arch_load.excerpt_revision(cloud_owner), 1)

  // F. Paged Cloud history (`offset: Some(1)` then `Minimal -> Detail` with 1-turn-stale `offset: Some(0)` cache) -> 0 bumps!
  let (_, opened_paged) = update(
    dispatch,
    OpenCloudConversation(account="fixture-user", session="cloud-a"),
    cold,
  )
  let p_req = opened_paged.cloud.conversations.get("cloud-a").unwrap().request
  let (_, paged_min) = update(
    dispatch,
    CloudAction(
      @cloud.Loaded(3, "cloud-a", p_req, {
        ..test_cloud_history("task-1", 5, "Turn 1", Some("etag-p1")),
        offset: Some(1),
      }),
    ),
    opened_paged,
  )
  assert_eq(paged_min.excerpt_revision(cloud_owner), 0)
  let (_, paged_to_detail) = update(
    dispatch,
    MinimalTranscriptChanged(false),
    paged_min,
  )
  let p_cache_req = paged_to_detail.cloud.conversations.get("cloud-a").unwrap().history_cache_request.unwrap()
  let (_, paged_stale_cache) = update(
    dispatch,
    CloudAction(
      @cloud.CachedHistoryLoaded(
        3,
        "cloud-a",
        p_cache_req,
        Some({
          ..test_cloud_history("task-0", 1, "Older turn 0", Some("etag-p0")),
          offset: Some(0),
        }),
      ),
    ),
    paged_to_detail,
  )
  let p_net_req = paged_stale_cache.cloud.conversations.get("cloud-a").unwrap().request
  let (_, paged_detail_loaded) = update(
    dispatch,
    CloudAction(
      @cloud.Loaded(3, "cloud-a", p_net_req, {
        ..test_cloud_history("task-1", 5, "Turn 1 detail", Some("etag-p1-d")),
        offset: Some(1),
      }),
    ),
    paged_stale_cache,
  )
  // `conv.records` now has [task-0, task-1]; latest turn is still `task-1` -> 0 spurious bumps!
  assert_eq(paged_detail_loaded.excerpt_revision(cloud_owner), 0)

  // G. Intermediate mid-turn Loaded (no `task_finished`) with `generating: false` must NOT suppress
  //    the final `Loaded(task-1, with task_finished)` bump!
  let (_, after_mid_loaded) = update(
    dispatch,
    CloudAction(@cloud.Loaded(3, "cloud-a", m_req, mid_turn_cache)),
    mid_cached,
  )
  assert_eq(after_mid_loaded.excerpt_revision(cloud_owner), 0)
  let m_req2 = after_mid_loaded.cloud.conversations.get("cloud-a").unwrap().request
  let (_, after_mid_loaded_done) = update(
    dispatch,
    CloudAction(
      @cloud.Loaded(
        3,
        "cloud-a",
        m_req2,
        test_cloud_history("task-1", 10, "Step 2 done", Some("etag-done-2")),
      ),
    ),
    after_mid_loaded,
  )
  assert_eq(after_mid_loaded_done.excerpt_revision(cloud_owner), 1)
}

///|
test "Live FsChanged (Host & Cloud), WorkspaceInvalidated, and composer shell completion bump excerpt_revision when idle" {
  let dispatch = test_dispatch()
  let synced = integrated_cloud_model()
  let cloud_owner = @interop.Cloud(account="fixture-user", session="cloud-a")
  assert_eq(synced.file_panel.owner, Some(cloud_owner))
  let before_rev = synced.excerpt_revision(cloud_owner)
  // Stale auth_epoch is ignored.
  let (_, ignored) = update(
    dispatch,
    FileEditor(
      @fileeditor.WorkspaceInvalidated(
        owner=cloud_owner,
        auth_epoch=synced.cloud.epoch - 1,
      ),
    ),
    synced,
  )
  assert_eq(ignored.excerpt_revision(cloud_owner), before_rev)
  // Matching idle Cloud owner and epoch bumps excerpt_revision.
  let (_, invalidated) = update(
    dispatch,
    FileEditor(
      @fileeditor.WorkspaceInvalidated(
        owner=cloud_owner,
        auth_epoch=synced.cloud.epoch,
      ),
    ),
    synced,
  )
  assert_eq(invalidated.excerpt_revision(cloud_owner), before_rev + 1)
  // Busy Cloud turn ignores WorkspaceInvalidated mid-turn.
  let busy_cloud_convs = invalidated.cloud.conversations.copy()
  busy_cloud_convs["cloud-a"] = {
    ..busy_cloud_convs["cloud-a"],
    generating: true,
  }
  let busy_cloud = {
    ..invalidated,
    cloud: { ..invalidated.cloud, conversations: busy_cloud_convs, },
  }
  let (_, busy_cloud_after) = update(
    dispatch,
    FileEditor(
      @fileeditor.WorkspaceInvalidated(
        owner=cloud_owner,
        auth_epoch=busy_cloud.cloud.epoch,
      ),
    ),
    busy_cloud,
  )
  assert_eq(busy_cloud_after.excerpt_revision(cloud_owner), before_rev + 1)

  // Host live FsChanged(Some([Modified(_)])) bumps when idle; baseline FsChanged(None), empty batches, wrong owner, and busy runs do not.
  let host_base = test_model()
  let host_owner = @interop.Host({
    channel: Local,
    session: host_base.active_session,
  })
  let host_ctx = file_ctx(host_base)
  let host_root = host_ctx.root().unwrap()
  let watch_gen = "\{host_ctx.watch_namespace}:\{host_base.file_panel.watch_generation}"
  let host_rev0 = host_base.excerpt_revision(host_owner)
  let (_, after_baseline) = update(
    dispatch,
    FileEditor(
      @fileeditor.FsChanged(root=host_root, generation=watch_gen, changes=None),
    ),
    host_base,
  )
  assert_eq(after_baseline.excerpt_revision(host_owner), host_rev0)
  let (_, after_fs_edit) = update(
    dispatch,
    FileEditor(
      @fileeditor.FsChanged(
        root=host_root,
        generation=watch_gen,
        changes=Some([@fileeditor.Modified(@pathx.Relative("src/budget.mbt"))]),
      ),
    ),
    after_baseline,
  )
  assert_eq(after_fs_edit.excerpt_revision(host_owner), host_rev0 + 1)
  let (_, after_empty) = update(
    dispatch,
    FileEditor(
      @fileeditor.FsChanged(
        root=host_root,
        generation=watch_gen,
        changes=Some([]),
      ),
    ),
    after_fs_edit,
  )
  assert_eq(after_empty.excerpt_revision(host_owner), host_rev0 + 1)
  let other_session_panel = {
    ..after_empty.file_panel,
    owner: Some(@interop.Host({ channel: Local, session: "other-session", })),
  }
  let (_, after_wrong_owner) = update(
    dispatch,
    FileEditor(
      @fileeditor.FsChanged(
        root=host_root,
        generation=watch_gen,
        changes=Some([@fileeditor.Modified(@pathx.Relative("src/budget.mbt"))]),
      ),
    ),
    { ..after_empty, file_panel: other_session_panel, },
  )
  assert_eq(after_wrong_owner.excerpt_revision(host_owner), host_rev0 + 1)
  assert_eq(
    after_wrong_owner.excerpt_revision(
      @interop.Host({ channel: Local, session: "other-session", }),
    ),
    0,
  )
  let busy_conv = after_empty.active_conversation().unwrap()
  let busy_host = after_empty.replace_conversation({
    ..busy_conv,
    run: Open(run_id="run-1", stage=Opened),
  })
  let (_, after_busy_fs) = update(
    dispatch,
    FileEditor(
      @fileeditor.FsChanged(
        root=host_root,
        generation=watch_gen,
        changes=Some([@fileeditor.Modified(@pathx.Relative("src/budget.mbt"))]),
      ),
    ),
    busy_host,
  )
  assert_eq(after_busy_fs.excerpt_revision(host_owner), host_rev0 + 1)

  // Composer `!cmd` completion bumps excerpt_revision for the owning conversation.
  let conv = host_base.active_conversation().unwrap()
  let with_shell = host_base.replace_conversation({
    ..conv,
    shell_commands: [{ id: "shell-1", command: "sed -i s/a/b/ f.txt", }],
  })
  let (_, after_shell) = shell_command_finished(
    dispatch,
    with_shell,
    "shell-1",
    Some(0),
    "",
    false,
  )
  assert_eq(after_shell.excerpt_revision(host_owner), host_rev0 + 1)
}
