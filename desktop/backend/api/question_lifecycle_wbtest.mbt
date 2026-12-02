///|
async test "turn settlement retires only outstanding questions from that run" {
  let state = ApiState(engine="unused")
  let EventSink(send) = state.sink()
  let tool = state.question_tools()[0]
  async fn ask(session : String) -> String {
    guard (tool.call)({
        session,
        arguments: { "questions": [{ "id": "q", "title": "Which?" }] },
      })
      is [Text(receipt)] &&
      @json.parse(receipt) is { "id": String(id), "status": "pending", .. } else {
      fail("expected a pending receipt")
    }
    id
  }
  for (run, session) in [("a", "first"), ("b", "second")] {
    send(
      Started(
        @json.from_json({ "run_id": Json(run), "session": Json(session) }),
      ),
    )
  }
  let accepted = ask("first")
  let expired = ask("first")
  let other = ask("second")
  let skip : @protocol.UserQuestionAnswer = {
    id: accepted,
    session: "first",
    answers: None,
  }
  state.questions.answer(skip)
  let before = state.questions.snapshot()
  send(Finished(@json.from_json({ "run_id": "a", "status": "interrupted" })))
  let after = state.questions.snapshot()
  assert_true(after.generation > before.generation)
  assert_eq(after.requests.map(r => r.id), [other])
  state.questions.answer(skip)
  assert_eq(state.questions.take_inputs().length(), 1)
  assert_true(
    (Some(state.questions.answer({ ..skip, id: expired, })) catch { _ => None })
    is None,
  )
  assert_true((Some(ask("first")) catch { _ => None }) is None)
  send(Finished(@json.from_json({ "run_id": "b", "status": "finished" })))
  assert_true(state.questions.snapshot().requests.is_empty())
  assert_true(state.questions.take_inputs().is_empty())
}
