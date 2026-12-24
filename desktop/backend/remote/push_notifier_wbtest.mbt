///|
test "a settled run pushes once with its session, and cancelling stays quiet" {
  let notifier = PushNotifier({
    approval_generation: 0,
    runs: [],
    settled: [],
    approvals: [],
  })
  let started : @protocol.StartedPayload = {
    run_id: "r1",
    submission_id: None,
    engine: None,
    model: None,
    max_steps: None,
    session: "s1",
    session_root: None,
  }
  fn finished(
    run_id : String,
    status : String,
    answer : String?,
  ) -> @protocol.Notification {
    AgentFinished({ run_id, status, answer, exit_code: None, })
  }
  assert_true(notifier.observe(AgentStarted(started)) is [])
  assert_true(
    notifier.observe(finished("r1", "finished", Some("  Done.  ")))
    is [Finished(session="s1", status="finished", answer=Some("Done."))],
  )
  // The hub can repeat a settlement; the run is already gone.
  assert_true(notifier.observe(finished("r1", "finished", None)) is [])
  notifier.observe(AgentStarted({ ..started, run_id: "r2", })) |> ignore
  assert_true(notifier.observe(finished("r2", "cancelled", None)) is [])
  notifier.observe(AgentStarted({ ..started, run_id: "r3", })) |> ignore
  assert_true(
    notifier.observe(finished("r3", "failed", Some("   ")))
    is [Finished(status="failed", answer=None, ..)],
  )
}

///|
test "runs without a known session push nothing" {
  let notifier = PushNotifier({
    approval_generation: 0,
    runs: [],
    settled: [],
    approvals: [],
  })
  let finished : @protocol.FinishedPayload = {
    run_id: "r-old",
    status: "finished",
    answer: None,
    exit_code: None,
  }
  // Started before this subscription and absent from its seed.
  assert_true(notifier.observe(AgentFinished(finished)) is [])
  // Not a durable conversation.
  notifier.observe(
    AgentStarted({
      run_id: "r-bare",
      submission_id: None,
      engine: None,
      model: None,
      max_steps: None,
      session: "",
      session_root: None,
    }),
  )
  |> ignore
  assert_true(
    notifier.observe(AgentFinished({ ..finished, run_id: "r-bare", })) is [],
  )
}

///|
test "the seed carries runs in flight and standing approvals" {
  let standing : @protocol.PendingApprovalPayload = {
    answered: false,
    id: "ap-1",
    session: "s1",
    run_id: Some("r-s1"),
    tool_name: "mbtx",
    detail: "run a snippet",
    body: None,
  }
  let notifier = PushNotifier({
    approval_generation: 0,
    runs: [
      {
        run_id: "r1",
        submission_id: None,
        engine: None,
        model: None,
        max_steps: None,
        session: "s1",
        session_root: None,
      },
    ],
    settled: [],
    approvals: [standing],
  })
  assert_true(
    notifier.observe(
      AgentFinished({
        run_id: "r1",
        status: "max_steps_exhausted",
        answer: None,
        exit_code: None,
      }),
    )
    is [Finished(session="s1", status="max_steps_exhausted", answer=None)],
  )
  // Standing at connect time: raised before this connection.
  assert_true(
    notifier.observe(AgentApprovals({ generation: 1, approvals: [standing], }))
    is [],
  )
}

///|
test "only approvals new to the snapshot and still unanswered push" {
  let notifier = PushNotifier({
    approval_generation: 0,
    runs: [],
    settled: [],
    approvals: [],
  })
  let first : @protocol.PendingApprovalPayload = {
    answered: false,
    id: "ap-1",
    session: "s1",
    run_id: Some("r-s1"),
    tool_name: "mbtx",
    detail: "run a snippet",
    body: None,
  }
  fn snapshot(
    generation : Int32,
    approvals : Array[@protocol.PendingApprovalPayload],
  ) -> @protocol.Notification {
    AgentApprovals({ generation, approvals, })
  }
  assert_true(
    notifier.observe(snapshot(1, [first]))
    is [Approval(session="s1", tool="mbtx", detail="run a snippet")],
  )
  // Republished with a second question: only that one is new.
  let second = { ..first, session: "s2", run_id: Some("r-s2"), }
  assert_true(
    notifier.observe(snapshot(2, [first, second]))
    is [Approval(session="s2", ..)],
  )
  // An accepted answer is not a question to announce.
  let answered = {
    ..first,
    session: "s3",
    run_id: Some("r-s3"),
    id: "ap-9",
    answered: true,
  }
  assert_true(notifier.observe(snapshot(3, [answered])) is [])
  // Resolved and asked again later under the same id: new again.
  notifier.observe(snapshot(4, [])) |> ignore
  assert_true(
    notifier.observe(snapshot(5, [first])) is [Approval(session="s1", ..)],
  )
}

///|
test "push text is trimmed and cut to the banner length on a character" {
  assert_eq(push_text("  ok \n"), "ok")
  assert_eq(push_text("月".repeat(200)), "月".repeat(180) + "…")
  assert_eq(push_text("😀".repeat(181)), "😀".repeat(180) + "…")
  assert_eq(push_text("a".repeat(180)), "a".repeat(180))
}
