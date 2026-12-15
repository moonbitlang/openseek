///|
fn Model::with_status_conversation(
  self : Model,
  change : (@cloud.Conversation) -> @cloud.Conversation,
) -> Model {
  let conversations = self.cloud.conversations.copy()
  conversations["cloud-a"] = change(conversations["cloud-a"])
  { ..self, cloud: { ..self.cloud, conversations, }, }
}

///|
test "Cloud status readiness ignores Local bridge and provider settings" {
  let cloud = integrated_cloud_model().with_dev(dev => {
    ..dev,
    bridge: BridgeLost("offline"),
  })
  assert_true(cloud.cloud_display_status() is Some(Ready))
  assert_true(cloud.display_status() is Unavailable("offline"))
  assert_true({ ..cloud, account: None, }.cloud_display_status() is None)
  assert_true(
    { ..cloud, cloud: { ..cloud.cloud, user_id: Some("another-account"), }, }.cloud_display_status()
    is None,
  )
  let host_model = test_model()
  assert_true(host_model.display_status() is Ready)
  assert_true(
    host_model.with_host_endpoint(deepseek_key_saved=false).display_status()
    is ApiKeyRequired,
  )
}

///|
test "Cloud status covers draft creation, loading, failure and archived read-only" {
  let model = integrated_cloud_model()
  let (_, draft) = update(test_dispatch(), CloudAction(@cloud.Create), model)
  assert_true(draft.cloud_display_status() is Some(Ready))
  assert_true(submit_blank_cloud(draft).cloud_display_status() is Some(Running))
  let loading = model.with_status_conversation(conv => {
    ..conv,
    loading: true,
  })
  assert_true(loading.cloud_display_status() is Some(Loading))
  let failed = loading.with_status_conversation(conv => {
    ..conv,
    loading: false,
    history_required: true,
    notice: Some(Failure(Unreachable)),
  })
  assert_true(failed.cloud_display_status() is Some(Errored))
  let archived = {
    ..model,
    cloud: {
      ..model.cloud,
      sessions: model.cloud.sessions.map(session => {
        ..session,
        archived: true,
      }),
    },
  }
  let status = archived.cloud_display_status().unwrap()
  assert_true(status is ReadOnly)
  assert_eq(status.label(), "Archived conversation · Read only")
  assert_true(status.kind() is Neutral)
  assert_eq(
    Status::Loading.label(locale=SimplifiedChinese),
    "正在加载对话…",
  )
}

///|
test "Cloud status reports admission and the existing engine step" {
  let model = integrated_cloud_model()
  let (_, sending) = update(
    test_dispatch(),
    ComposerAction(
      @composer.DraftSubmitted(identity=model.composer_input().identity, draft={
        task: "hello",
        images: [],
        mentions: [],
      }),
    ),
    model,
  )
  assert_true(sending.cloud_display_status() is Some(Running))
  let running = sending.with_status_conversation(conv => {
    ..conv,
    generating: true,
    pending: None,
    heartbeat: Some({
      stage: @transcript.Working,
      step: None,
      started_ms: None,
      tokens: 0,
    }),
  })
  assert_true(running.cloud_display_status() is Some(Running))
  let step = running.with_status_conversation(conv => {
    ..conv,
    heartbeat: Some({
      stage: @transcript.Working,
      step: Some(3),
      started_ms: None,
      tokens: 0,
    }),
    retrying: Some(
      @transcript.Retrying(attempt=1, max_attempts=3, reason="network"),
    ),
  })
  assert_true(step.cloud_display_status() is Some(Step(Some(3))))
  let polled = running.with_status_conversation(conv => {
    ..conv,
    heartbeat: None,
  })
  assert_true(polled.cloud_display_status() is Some(Running))
}

///|
test "Cloud status uses the authoritative result and clears it for the next task" {
  let model = integrated_cloud_model()
  for
    (outer, wire, label, css) in [
      ("completed", "completed", "Finished", "ok"),
      ("completed", "ok", "Finished", "ok"),
      ("incomplete", "context_yield", "Context limit reached", "warn"),
      ("failed", "max_steps_exhausted", "Max steps exhausted", "warn"),
      ("failed", "aborted", "Aborted", "warn"),
      ("failed", "failed", "Failed", "danger"),
    ] {
    let finished = model.with_status_conversation(conv => {
      ..conv,
      records: [
        {
          task_id: "previous-task",
          kind: "task_finished",
          data: { "status": Json(outer), "result": { "status": Json(wire) } },
          engine_sequence: None,
          created_at: 100,
        },
      ],
    })
    let status = finished.cloud_display_status().unwrap()
    assert_eq(status.label(), label)
    assert_eq(status.kind().css(), css)
    for kind in ["user", "task_started"] {
      let next = finished.with_status_conversation(conv => {
        ..conv,
        events: [
          {
            session_id: "cloud-a",
            task_id: "next-task",
            seq: 1,
            kind,
            data: {},
          },
        ],
      })
      assert_true(next.cloud_display_status() is Some(Ready))
    }
    let streamed = model.with_status_conversation(conv => {
      ..conv,
      events: [
        {
          session_id: "cloud-a",
          task_id: "task",
          seq: 1,
          kind: "task_finished",
          data: { "status": Json(outer), "result": { "status": Json(wire) } },
        },
      ],
    })
    assert_eq(streamed.cloud_display_status().unwrap().label(), label)
  }
  let failed = model.with_status_conversation(conv => {
    ..conv,
    records: [
      {
        task_id: "task",
        kind: "task_finished",
        data: { "status": "failed", "reason": "host failure" },
        engine_sequence: None,
        created_at: 100,
      },
    ],
  })
  assert_true(failed.cloud_display_status() is Some(Failed))
  assert_true(
    cloud_record_status(Ready, "task_finished", {
      "status": "failed",
      "result": { "status": "completed" },
      "reason": "persistence failure",
    })
    is Failed,
  )
}

///|
test "Cloud submission renders user prompt immediately across creation, admission, and failure" {
  let dispatch = test_dispatch()
  let (_, draft) = update(
    dispatch,
    CloudAction(@cloud.Create),
    integrated_cloud_model(),
  )
  let sending = submit_blank_cloud(draft)
  let draft_id = sending.cloud.creation.unwrap().id
  let draft_conv = sending.cloud.conversations[draft_id]
  assert_true(sending.composer_input().detach_pending_submission)
  assert_true(cloud_transcript_run(draft_conv) is Some({ stage: Working, .. }))
  let draft_rows = cloud_transcript_rows(Some(draft_conv), English)
  assert_eq(draft_rows.length(), 1)
  assert_eq(draft_rows[0].item.text(), Some("First Cloud message"))
  let request = sending.cloud.creation.unwrap().request
  let (_, failed) = update(
    dispatch,
    CloudAction(@cloud.CreateFailed(3, request, Http(503))),
    sending,
  )
  let failed_conv = failed.cloud.conversations[draft_id]
  assert_false(failed.composer_input().detach_pending_submission)
  assert_true(cloud_transcript_run(failed_conv) is None)
  // Only the failure notice remains once creation fails; the composer keeps the draft.
  let failed_rows = cloud_transcript_rows(Some(failed_conv), English)
  assert_false(failed_rows.any(row => row.item.kind is User(..)))
  let (_, created) = update(
    dispatch,
    CloudAction(@cloud.Created(3, request, "new-cloud")),
    sending,
  )
  let created_conv = created.cloud.conversations["new-cloud"]
  assert_true(created.chat_column() is CloudTranscript(..))
  assert_true(created.cloud_display_status() is Some(Running))
  assert_true(created.composer_input().detach_pending_submission)
  assert_true(
    cloud_transcript_run(created_conv) is Some({ stage: Working, .. }),
  )
  let created_rows = cloud_transcript_rows(Some(created_conv), English)
  assert_eq(created_rows.length(), 1)
  assert_eq(created_rows[0].item.text(), Some("First Cloud message"))
}

///|
test "Cloud admitted prompt precedes fast task_finished failure" {
  let dispatch = test_dispatch()
  let existing = integrated_cloud_model()
  let (_, sending) = update(
    dispatch,
    ComposerAction(
      @composer.DraftSubmitted(identity=existing.composer_input().identity, draft={
        task: "Fast failing turn",
        images: [],
        mentions: [],
      }),
    ),
    existing,
  )
  let req = sending.cloud.conversations["cloud-a"].request
  let (_, started) = update(
    dispatch,
    CloudAction(
      @cloud.StreamEvent(3, "cloud-a", req, {
        session_id: "cloud-a",
        task_id: "task-fast",
        seq: 1,
        kind: "task_started",
        data: {},
      }),
    ),
    sending,
  )
  let (_, fast_failed) = update(
    dispatch,
    CloudAction(
      @cloud.StreamEvent(
        3,
        "cloud-a",
        started.cloud.conversations["cloud-a"].request,
        {
          session_id: "cloud-a",
          task_id: "task-fast",
          seq: 2,
          kind: "task_finished",
          data: { "status": "failed", "reason": "Engine crashed" },
        },
      ),
    ),
    started,
  )
  let rows = cloud_transcript_rows(
    Some(fast_failed.cloud.conversations["cloud-a"]),
    English,
  )
  assert_eq(rows.length(), 3)
  assert_true(
    rows[1].item.kind is User(content~) && content.text() == "Fast failing turn",
  )
  assert_true(rows[2].item.kind is Failure("Engine crashed"))
}
