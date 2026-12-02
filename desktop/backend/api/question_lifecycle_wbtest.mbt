///|
async test "finish expires only unanswered cards from the settled run" {
  let state = ApiState(engine="unused")
  let EventSink(send) = state.sink()
  let service = state.hub.questions
  let payload : @protocol.AskUserPayload = {
    questions: [{ id: "q", title: "Which?", options: None, }],
  }
  send(Started(@json.from_json({ "run_id": "r", "session": "chat" })))
  let expired = service.request("chat", payload)
  let accepted = service.request("chat", payload)
  let other = service.request("other", payload)
  let skip : @protocol.UserQuestionAnswer = {
    id: accepted,
    session: "chat",
    answers: None,
  }
  service.answer(skip)
  send(Finished(@json.from_json({ "run_id": "r", "status": "interrupted" })))
  assert_eq(service.snapshot().requests.map(q => q.id), [other])
  assert_true(
    (Some(service.answer({ ..skip, id: expired, })) catch { _ => None }) is None,
  )
  service.answer(skip)
  assert_eq(service.take_inputs().length(), 1)
  send(Connected({ protocol: None, }))
  assert_true(service.snapshot().requests.is_empty())
  assert_true(service.take_inputs().is_empty())
}
