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
test "Cloud context yield ignores Local bridge and requires matching active account" {
  let yielded = integrated_cloud_model()
    .with_dev(dev => { ..dev, bridge: BridgeLost("offline"), })
    .with_status_conversation(conv => {
      ..conv,
      records: [
        {
          task_id: "task-1",
          kind: "task_finished",
          data: {
            "status": "incomplete",
            "result": { "status": "context_yield" },
          },
          engine_sequence: None,
          created_at: 100,
        },
      ],
    })
  assert_true(yielded.cloud_context_yielded())
  assert_false({ ..yielded, account: None, }.cloud_context_yielded())
  assert_false(
    {
      ..yielded,
      cloud: { ..yielded.cloud, user_id: Some("another-account"), },
    }.cloud_context_yielded(),
  )
  assert_false(
    yielded
    .with_status_conversation(conv => { ..conv, loading: true, })
    .cloud_context_yielded(),
  )
  assert_false(
    yielded
    .with_status_conversation(conv => {
      ..conv,
      notice: Some(Failure(Unreachable)),
    })
    .cloud_context_yielded(),
  )
  assert_false(
    yielded
    .with_status_conversation(conv => { ..conv, generating: true, })
    .cloud_context_yielded(),
  )
  let archived = {
    ..yielded,
    cloud: {
      ..yielded.cloud,
      sessions: yielded.cloud.sessions.map(session => {
        ..session,
        archived: true,
      }),
    },
  }
  assert_false(archived.cloud_context_yielded())
  let host_model = test_model()
  assert_true(host_model.settings_status() is Ready)
  assert_true(
    host_model.with_host_endpoint(deepseek_key_saved=false).settings_status()
    is ApiKeyRequired,
  )
}

///|
test "Cloud outcome uses the authoritative result and clears it for the next task" {
  let model = integrated_cloud_model()
  for
    (outer, wire, expected) in [
      ("completed", "completed", RunOutcome::Completed),
      ("completed", "ok", RunOutcome::Completed),
      ("incomplete", "context_yield", RunOutcome::ContextYield),
      ("failed", "max_steps_exhausted", RunOutcome::MaxStepsExhausted),
      ("failed", "aborted", RunOutcome::Aborted),
      ("failed", "failed", RunOutcome::RunFailed),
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
    assert_true(
      cloud_recorded_outcome(finished.cloud.conversations["cloud-a"]) ==
      Some(expected),
    )
    assert_eq(finished.cloud_context_yielded(), expected is ContextYield)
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
      assert_true(
        cloud_recorded_outcome(next.cloud.conversations["cloud-a"]) is None,
      )
      assert_false(next.cloud_context_yielded())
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
    assert_true(
      cloud_recorded_outcome(streamed.cloud.conversations["cloud-a"]) ==
      Some(expected),
    )
    assert_eq(streamed.cloud_context_yielded(), expected is ContextYield)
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
  assert_true(
    cloud_recorded_outcome(failed.cloud.conversations["cloud-a"])
    is Some(RunFailed),
  )
  assert_true(
    cloud_record_outcome(None, "task_finished", {
      "status": "failed",
      "result": { "status": "completed" },
      "reason": "persistence failure",
    })
    is Some(RunFailed),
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
