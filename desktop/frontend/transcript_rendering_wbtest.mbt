///|
test "submitted Host prompt appears immediately and hands off strictly by submission_id" {
  let dispatch = test_dispatch()
  let model = test_model()
  let identity = model.composer_input().identity
  let (_, submitted) = update(
    dispatch,
    ComposerAction(
      @composer.DraftSubmitted(identity~, draft={
        images: [],
        task: "Hello right away",
        mentions: [],
      }),
    ),
    model,
  )
  assert_true(submitted.display_status() is Running)
  assert_eq(
    submitted.display_status().label(locale=SimplifiedChinese),
    "运行中",
  )
  assert_true(
    submitted.local_transcript_run(submitted.active())
    is Some({ stage: Working, .. }),
  )
  let initial_rows = host_transcript_rows(
    submitted.transcript_content(),
    submitted.active_conversation(),
  )
  assert_eq(initial_rows.length(), 1)
  assert_eq(initial_rows[0].item.text(), Some("Hello right away"))
  assert_eq(submitted.active().sent_prompts(shell=true), ["Hello right away"])
  guard submitted.active().pending_prompt is Some({ submission_id, .. }) else {
    fail("expected pending prompt")
  }
  // A peer commit carrying identical text without our submission_id must not
  // claim or retire this client's provisional row.
  let (_, peer_committed) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-test",
      sequence=1,
      ts=None,
      item=@protocol.User({
        content: Content([Text("Hello right away")]),
        submission_id: Some("peer-submission"),
      }),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    submitted,
  )
  assert_eq(peer_committed.active().prompt_previews.length(), 1)
  assert_eq(
    host_transcript_rows(
      peer_committed.transcript_content(),
      peer_committed.active_conversation(),
    ).length(),
    2,
  )
  // `Started` triggers a reload and `StartResponded` retires `pending_prompt`
  // before the engine follower broadcasts the durable `User` commit.
  let (_, started) = update_dev(
    dispatch,
    Started(
      run_id="r-immediate",
      session="desktop-test",
      model=Deepseek(V4Pro),
      max_steps=1000,
      session_root=Some(@interop.ChannelId::Local.test_store_root()),
      submission_id=Some(submission_id),
    ),
    submitted,
  )
  let (_, responded) = update_dev(
    dispatch,
    StartResponded(
      session="desktop-test",
      submission_id~,
      run_id="r-immediate",
      status="accepted",
      exit_code=0,
    ),
    started,
  )
  assert_true(responded.active().pending_prompt is None)
  assert_eq(unlisted_conversation_label(responded.active()), "Hello right away")
  let responded_rows = host_transcript_rows(
    responded.transcript_content(),
    responded.active_conversation(),
  )
  assert_eq(responded_rows.length(), 1)
  assert_eq(responded_rows[0].item.text(), Some("Hello right away"))
  // Buffered commit during reload stays deduplicated once the snapshot drains.
  let (_, buffered) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-test",
      sequence=1,
      ts=None,
      item=@protocol.User({
        content: Content([Text("Hello right away")]),
        submission_id: Some(submission_id),
      }),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    responded,
  )
  assert_eq(
    host_transcript_rows(
      buffered.transcript_content(),
      buffered.active_conversation(),
    ).length(),
    1,
  )
  guard buffered.active().sync is Reloading(generation~, ..) else {
    fail("expected reload in flight")
  }
  let (_, settled) = update_dev(
    dispatch,
    SessionRefreshed(
      session="desktop-test",
      user_submissions=[],
      items=[],
      watermark=0,
      goal=None,
      goal_markers=[],
      prediction=None,
      generation~,
    ),
    buffered,
  )
  assert_true(settled.active().prompt_previews.is_empty())
  let settled_rows = host_transcript_rows(
    settled.transcript_content(),
    settled.active_conversation(),
  )
  assert_eq(settled_rows.map(row => row.identity), ["s1"])
  assert_eq(settled_rows[0].item.text(), Some("Hello right away"))
}

///|
test "rejected Host start removes provisional transcript row and restores composer draft" {
  let dispatch = test_dispatch()
  let model = test_model()
  let identity = model.composer_input().identity
  let (_, submitted) = update(
    dispatch,
    ComposerAction(
      @composer.DraftSubmitted(identity~, draft={
        images: [],
        task: "Recover on rejection",
        mentions: [],
      }),
    ),
    model,
  )
  assert_eq(
    host_transcript_rows(
      submitted.transcript_content(),
      submitted.active_conversation(),
    ).length(),
    1,
  )
  guard submitted.active().pending_prompt is Some({ submission_id, .. }) else {
    fail("expected pending prompt")
  }
  let (_, rejected) = update_dev(
    dispatch,
    StartRejected(session="desktop-test", submission_id~, message="engine busy"),
    submitted,
  )
  assert_true(
    host_transcript_rows(
      rejected.transcript_content(),
      rejected.active_conversation(),
    ).is_empty(),
  )
  assert_eq(rejected.active().task, "Recover on rejection")
}

///|
test "promoted queued follow-up and applied steer stay visible without duplicating late receipts" {
  let dispatch = test_dispatch()
  let conv = {
    ..test_conversation(),
    queued_inputs: [{ id: "queued-1", content: "Next question", images: [], }],
  }
  let model = test_model().replace_conversation(conv)
  let (_, started) = update_dev(
    dispatch,
    Started(
      run_id="r-promoted",
      session="desktop-test",
      model=Deepseek(V4Pro),
      max_steps=1000,
      session_root=Some(@interop.ChannelId::Local.test_store_root()),
      submission_id=Some("queued-1"),
    ),
    model,
  )
  assert_true(started.active().queued_inputs.is_empty())
  let rows = host_transcript_rows(
    started.transcript_content(),
    started.active_conversation(),
  )
  assert_eq(rows.length(), 1)
  assert_eq(rows[0].item.text(), Some("Next question"))

  // Settle initial reload so we can test both orderings of `SteerApplied` vs
  // `SessionCommitted(User)` on an open run.
  guard started.active().sync is Reloading(generation~, ..) else {
    fail("expected reload")
  }
  let (_, running) = update_dev(
    dispatch,
    SessionRefreshed(
      session="desktop-test",
      user_submissions=["queued-1"],
      items=[
        {
          kind: User(content=Content([Text("Next question")])),
          ts: None,
          sequence: Some(1),
        },
      ],
      watermark=1,
      goal=None,
      goal_markers=[],
      prediction=None,
      generation~,
    ),
    started,
  )
  let identity = running.composer_input().identity
  let (_, steered) = update(
    dispatch,
    ComposerAction(
      @composer.FollowupSubmitted(
        identity~,
        draft={ images: [], task: "Steered mid-run", mentions: [], },
        choice=SteerNow,
        attachments=[],
      ),
    ),
    running,
  )
  let steer_id = steered.active().pending_steers[0].submission_id

  // Order 1: `SteerApplied` arrives before `SessionCommitted(User)`.
  let (_, applied_first) = update_dev(
    dispatch,
    Engine(
      Some("r-promoted"),
      @wire.SteerApplied(
        kind="prompt",
        content=Content([Text("Steered mid-run")]),
        submission_id=Some(steer_id),
      ),
      session="desktop-test",
    ),
    steered,
  )
  assert_true(applied_first.active().pending_steers.is_empty())
  let applied_rows = host_transcript_rows(
    applied_first.transcript_content(),
    applied_first.active_conversation(),
  )
  assert_eq(applied_rows.map(row => row.item.text()), [
    Some("Next question"),
    Some("Steered mid-run"),
  ])
  let (_, committed_after) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-test",
      sequence=2,
      ts=None,
      item=@protocol.User({
        content: Content([Text("Steered mid-run")]),
        submission_id: Some(steer_id),
      }),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    applied_first,
  )
  assert_true(committed_after.active().prompt_previews.is_empty())
  assert_eq(
    host_transcript_rows(
      committed_after.transcript_content(),
      committed_after.active_conversation(),
    ).length(),
    2,
  )

  // Order 2: `SessionCommitted(User)` arrives before `SteerApplied`.
  let (_, committed_first) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-test",
      sequence=2,
      ts=None,
      item=@protocol.User({
        content: Content([Text("Steered mid-run")]),
        submission_id: Some(steer_id),
      }),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    steered,
  )
  let (_, applied_after) = update_dev(
    dispatch,
    Engine(
      Some("r-promoted"),
      @wire.SteerApplied(
        kind="prompt",
        content=Content([Text("Steered mid-run")]),
        submission_id=Some(steer_id),
      ),
      session="desktop-test",
    ),
    committed_first,
  )
  assert_true(applied_after.active().prompt_previews.is_empty())
  assert_eq(
    host_transcript_rows(
      applied_after.transcript_content(),
      applied_after.active_conversation(),
    ).length(),
    2,
  )
}
