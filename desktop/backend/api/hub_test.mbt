///|
/// A resolution names both a session and an id. The id half matters because a
/// late one must not retire whatever has since taken that session's slot.
test "a resolution for a superseded id leaves the standing question" {
  let state = @api.ApiState(engine="unused")
  state.publish(
    AgentEvent({
      session: "s1",
      run_id: Some("r1"),
      event: ApprovalRequested(
        id="ap-7",
        tool_name="mbtx",
        detail="run with no sandbox policy",
        body=None,
      ),
    }),
  )
  state.publish(
    AgentEvent({
      session: "s1",
      run_id: Some("r1"),
      event: ApprovalResolved(id="ap-1", outcome="allowed_once"),
    }),
  )
  guard state.runs().approvals is [standing] else {
    fail("a resolution for another id retired the standing question")
  }
  assert_eq(standing.id, "ap-7")
}

///|
/// The hub retains a standing question the same way it retains an active run,
/// and for the same reason: it is live state a reloading client cannot rebuild
/// from anywhere else. The transcript comes back from the durable record; an
/// approval request was never in it.
test "a standing question is replayed until it is answered" {
  let state = @api.ApiState(engine="unused")
  state.publish(
    AgentEvent({
      session: "s1",
      run_id: Some("r1"),
      event: ApprovalRequested(
        id="ap-1",
        tool_name="mbtx",
        detail="run with no sandbox policy",
        body=Some("fn main { println(1) }"),
      ),
    }),
  )
  guard state.runs().approvals is [pending] else {
    fail("the question was not retained")
  }
  // Everything a rejoining client needs to render it AND answer it — the id
  // above all, since a replay must address the question the engine is blocked
  // on rather than open a new one.
  assert_eq(pending.id, "ap-1")
  assert_eq(pending.session, "s1")
  assert_eq(pending.run_id, Some("r1"))
  assert_eq(pending.body, Some("fn main { println(1) }"))
  // Settled by whoever answered it — this client or another — and gone for
  // everyone at once.
  state.publish(
    AgentEvent({
      session: "s1",
      run_id: Some("r1"),
      event: ApprovalResolved(id="ap-1", outcome="allowed_once"),
    }),
  )
  guard state.runs().approvals is [] else {
    fail("an answered question was still replayed")
  }
}

///|
/// Two conversations blocked at once are two questions, and answering one
/// retires exactly one. The hub is host-wide while a question belongs to one
/// session's engine, so this is the isolation the session key buys.
test "questions from two engines are kept and retired independently" {
  let state = @api.ApiState(engine="unused")
  for session in ["s1", "s2"] {
    state.publish(
      AgentEvent({
        session,
        run_id: Some("r-" + session),
        event: ApprovalRequested(
          id="ap-" + session,
          tool_name="mbtx",
          detail="run with no sandbox policy",
          body=Some("// " + session),
        ),
      }),
    )
  }
  guard state.runs().approvals is [first, second] else {
    fail("one of the two questions was lost")
  }
  assert_true(
    (first.session == "s1" && second.session == "s2") ||
    (first.session == "s2" && second.session == "s1"),
  )
  state.publish(
    AgentEvent({
      session: "s1",
      run_id: Some("r-s1"),
      event: ApprovalResolved(id="ap-s1", outcome="allowed_once"),
    }),
  )
  guard state.runs().approvals is [survivor] else {
    fail("resolving one question disturbed the other")
  }
  assert_eq(survivor.session, "s2")
  assert_eq(survivor.body, Some("// s2"))
}

///|
test "a resolution from an older run cannot retire a reused approval id" {
  let state = @api.ApiState(engine="unused")
  state.publish(
    AgentEvent({
      session: "s1",
      run_id: Some("new-run"),
      event: ApprovalRequested(
        id="ap-reused",
        tool_name="mbtx",
        detail="demo",
        body=None,
      ),
    }),
  )
  state.publish(
    AgentEvent({
      session: "s1",
      run_id: Some("old-run"),
      event: ApprovalResolved(id="ap-reused", outcome="allowed_once"),
    }),
  )
  guard state.runs().approvals is [pending] else {
    fail("stale resolution removed the current run's question")
  }
  assert_eq(pending.run_id, Some("new-run"))
}
