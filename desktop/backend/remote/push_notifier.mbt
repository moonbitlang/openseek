// What the relay is told to push while this host is registered: the two
// moments the window raises a system banner for (frontend/
// system_notification.mbt), derived from the hub instead of the page, so a
// closed phone app hears about them too. The relay fans each `notify` frame
// out as Web Push (docs/protocols/remote-protocol.md, `notify`).

///|
/// The window's banner length; the frame carries no more than it shows.
const PushTextMaxChars = 180

///|
/// The hub state the push triggers depend on, kept from the moment the
/// subscription was installed.
priv struct PushNotifier {
  // Runs in flight by run id, for the session their settlement names.
  // `agent.finished` carries no session.
  runs : Map[String, String]
  // Every approval in the latest snapshot, by `session` and id. Only an
  // approval missing from it is new; the snapshot is republished whole on
  // every change.
  mut known_approvals : Set[(String, String)]
}

///|
/// Start from what was already true when the subscription began: runs that
/// started before it can still settle, and approvals standing at that moment
/// were raised before this connection and are never announced.
fn PushNotifier::PushNotifier(seed : @protocol.RunsReply) -> PushNotifier {
  let runs = Map([])
  for started in seed.runs {
    if !started.session.is_empty() {
      runs[started.run_id] = started.session
    }
  }
  { runs, known_approvals: approval_keys(seed.approvals), }
}

///|
fn approval_keys(
  approvals : Array[@protocol.PendingApprovalPayload],
) -> Set[(String, String)] {
  Set::from_iter(
    approvals.iter().map(approval => (approval.session, approval.id)),
  )
}

///|
/// The notifications this subscription needs.
fn push_relevant(notification : @protocol.Notification) -> Bool {
  notification is (AgentStarted(_) | AgentFinished(_) | AgentApprovals(_))
}

///|
fn PushNotifier::observe(
  self : PushNotifier,
  notification : @protocol.Notification,
) -> Array[@tunnel.PushEvent] {
  match notification {
    // A start without a durable session has no conversation to open.
    AgentStarted(started) if !started.session.is_empty() => {
      self.runs[started.run_id] = started.session
      []
    }
    AgentFinished(finished) => {
      // A repeated settlement finds its run already gone: one push per run.
      guard self.runs.get(finished.run_id) is Some(session) else { return [] }
      self.runs.remove(finished.run_id)
      // Cancelling is the user's own action and stays quiet, as in the window.
      guard finished.status != "cancelled" else { return [] }
      let answer = finished.answer
        .map(push_text)
        .filter(answer => !answer.is_empty())
      [Finished(session~, status=finished.status, answer~)]
    }
    AgentApprovals(snapshot) => {
      let events : Array[@tunnel.PushEvent] = []
      for approval in snapshot.approvals {
        if !approval.answered &&
          !self.known_approvals.contains((approval.session, approval.id)) {
          events.push(
            Approval(
              session=approval.session,
              tool=approval.tool_name,
              detail=push_text(approval.detail),
            ),
          )
        }
      }
      self.known_approvals = approval_keys(snapshot.approvals)
      events
    }
    _ => []
  }
}

///|
/// Trim and cut to the banner length on a character boundary.
fn push_text(text : String) -> String {
  let out = StringBuilder()
  for index, ch in text.trim() {
    if index >= PushTextMaxChars {
      out.write_char('…')
      break
    }
    out.write_char(ch)
  }
  out.to_string()
}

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
