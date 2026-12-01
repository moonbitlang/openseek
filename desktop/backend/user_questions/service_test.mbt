///|
fn payload() -> @protocol.AskUserPayload {
  {
    questions: [
      { id: "plan", title: "Which plan?", options: Some(["A", "B"]), },
    ],
  }
}

///|
test "an answer or skip is queued exactly once for the original conversation" {
  for skip in [false, true] {
    let service = @user_questions.Service()
    let id = service.request("chat", payload())
    assert_eq(service.snapshot().requests[0].id, id)
    assert_true(service.take_inputs().is_empty())
    let values = { "plan": "My own plan" }
    let answer : @protocol.UserQuestionAnswer = {
      id,
      session: "chat",
      answers: if skip {
        None
      } else {
        Some(values)
      },
    }
    service.answer(answer)
    service.answer(answer)
    values["plan"] = "changed externally"
    guard service.take_inputs() is [(session, text, delivery_id)] else {
      fail("expected one session input")
    }
    assert_eq(session, "chat")
    assert_eq(delivery_id, id + "-result")
    assert_eq(
      @message_context.parse(text),
      Some(
        @message_context.UserQuestionResponse(
          request_id=id,
          questions=payload().questions,
          answers=if skip { None } else { Some({ "plan": "My own plan" }) },
        ),
      ),
    )
    assert_true(service.take_inputs().is_empty())
    assert_true(service.snapshot().requests.is_empty())
  }
}

///|
test "answers are scoped, complete, and first-writer wins across clients" {
  let service = @user_questions.Service()
  ignore(
    service.request("chat", {
      questions: [
        { id: "one", title: "First?", options: None, },
        { id: "two", title: "Second?", options: None, },
      ],
    }),
  )
  let pending = service.snapshot()
  let id = pending.requests[0].id
  let invalid : Array[@protocol.UserQuestionAnswer] = [
    { id, session: "other", answers: None, },
    { id: "missing", session: "chat", answers: None, },
    { id, session: "chat", answers: Some({ "one": "A" }), },
    { id, session: "chat", answers: Some({ "one": "A", "two": "  " }), },
    { id, session: "chat", answers: Some({ "one": "A", "wrong": "B" }), },
  ]
  for answer in invalid {
    let rejected = try {
      service.answer(answer)
      false
    } catch {
      _ => true
    }
    assert_true(rejected)
    assert_eq(service.snapshot(), pending)
  }
  let answer : @protocol.UserQuestionAnswer = {
    id,
    session: "chat",
    answers: Some({ "one": "A", "two": "B" }),
  }
  service.answer(answer)
  let resolved = service.snapshot()
  service.answer(answer)
  assert_eq(service.snapshot(), resolved)
  let rejected = try {
    service.answer({ ..answer, answers: None, })
    false
  } catch {
    _ => true
  }
  assert_true(rejected)
  assert_eq(service.snapshot(), resolved)
}

///|
async test "failed answer delivery is reported without resending" {
  let errors : Array[String] = []
  let service = @user_questions.Service()
  let id = service.request("chat", payload())
  let calls : Array[String] = []
  @async.with_timeout(1000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => {
        service.run(
          (_, _, id) => {
            calls.push(id)
            fail("session unavailable")
          },
          (_, error) => errors.push(error),
        )
      })
      service.answer({ id, session: "chat", answers: None, })
      while errors.is_empty() {
        @async.sleep(1)
      }
      assert_true(errors[0].contains("session unavailable"))
      assert_eq(calls.length(), 1)
    })
  })
}
