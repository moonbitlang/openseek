///|
async test "restore pending questions and recover an accepted answer until its input is committed" {
  let store = new_store()
  defer @fs.remove(store.root(), recursive=true)
  let id = @agent_session.SessionId("q-session")
  let session = @agent_session.Session(id, system_prompt="test")
  store.create(session)
  let request : @protocol.PendingUserQuestion = {
    id: "req",
    session: id.value(),
    questions: [{ id: "q", title: "Which?", options: None, }],
  }
  ignore(store.append(session, QuestionRequested(request)))
  let restored = store.load(id)
  assert_eq(restored.questions().snapshot().requests, [request])
  assert_true(
    restored
    .questions()
    .needs_resolution({ id: "req", session: "other", answers: None, })
    is Err(_),
  )
  assert_true(
    restored
    .questions()
    .needs_resolution({ id: "req", session: id.value(), answers: Some({}), })
    is Err(_),
  )
  let fork = restored.fork(SessionId("child"), system_prompt="test")
  assert_true(fork.questions().snapshot().requests.is_empty())
  let answer : @protocol.UserQuestionAnswer = {
    id: "req",
    session: id.value(),
    answers: Some({ "q": "A" }),
  }
  assert_true(restored.questions().needs_resolution(answer) is Ok(true))
  ignore(store.append(restored, QuestionResolved(answer)))
  let accepted = store.load(id)
  let state = accepted.questions()
  assert_true(state.snapshot().requests.is_empty())
  assert_true(state.needs_resolution(answer) is Ok(false))
  assert_true(state.needs_resolution({ ..answer, answers: None, }) is Err(_))
  guard state.undelivered() is [(saved, input)] else {
    fail("expected pending delivery")
  }
  assert_eq(saved, answer)
  assert_eq(input.submission_id, "req-result")
  assert_true(input.text.contains("<answer>A</answer>"))
  ignore(
    store.append(
      accepted,
      User(
        UserMessage(
          Content([Text(input.text)]),
          submission_id=input.submission_id,
        ),
      ),
    ),
  )
  let delivered = store.load(id).questions()
  assert_true(delivered.undelivered().is_empty())
  assert_true(delivered.needs_resolution(answer) is Ok(false))
  assert_true(delivered.input(answer.id) is None)
}
