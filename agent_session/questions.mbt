///|
/// Derived from the journal on engine startup. Forks copy transcript records
/// but can only answer questions created in their own session.
struct SessionQuestions {
  session : String
  requests : Map[String, @protocol.PendingUserQuestion]
  pending : Map[String, @protocol.PendingUserQuestion]
  answers : Map[String, @protocol.UserQuestionAnswer]
  receipts : Set[String]
  generation : Int32
}

///|
/// Replay question requests, answers and user input receipts from this session.
pub fn Session::questions(
  self : Session,
  turn_start : Int32?,
) -> SessionQuestions {
  let state : SessionQuestions = {
    session: self.id.value(),
    requests: {},
    pending: {},
    answers: {},
    receipts: Set([]),
    // Closing a turn can change its cards without writing another journal
    // item (e.g. stop or process exit). Reserve that sequence's next generation.
    generation: self.last_sequence * 2 +
    (if turn_start is None { 1 } else { 0 }),
  }
  for event in self.events {
    match event.item {
      QuestionRequested(q) if q.session == state.session => {
        state.requests[q.id] = q
        if turn_start is Some(start) && event.sequence > start {
          state.pending[q.id] = q
        }
      }
      QuestionResolved(a) if a.session == state.session => {
        state.answers[a.id] = a
        state.pending.remove(a.id)
      }
      User({ submission_id: Some(id), .. }) => state.receipts.insert(id)
      _ => ()
    }
  }
  state
}

///|
/// Return still-open cards in request order.
pub fn SessionQuestions::snapshot(
  self : SessionQuestions,
) -> @protocol.UserQuestionSnapshot {
  { generation: self.generation, requests: self.pending.values().collect(), }
}

///|
/// True if the engine must commit a new resolution before replying.
pub fn SessionQuestions::needs_resolution(
  self : SessionQuestions,
  answer : @protocol.UserQuestionAnswer,
) -> Result[Bool, String] {
  guard answer.session == self.session &&
    self.requests.get(answer.id) is Some(request) else {
    return Err("question request no longer exists in this session")
  }
  if self.answers.get(answer.id) is Some(first) {
    return if first == answer {
      Ok(false)
    } else {
      Err("question was already answered")
    }
  }
  guard self.pending.contains(answer.id) else {
    return Err("the asking turn has ended")
  }
  guard request.accepts(answer) else {
    return Err("answer every question, or skip the request")
  }
  Ok(true)
}

///|
/// Build the normal session input, unless its durable receipt already exists.
pub fn SessionQuestions::input(
  self : SessionQuestions,
  question_id : String,
) -> @protocol.QuestionInput? {
  guard self.answers.get(question_id) is Some(answer) else { return None }
  let id = answer.submission_id()
  guard !self.receipts.contains(id) &&
    self.requests.get(answer.id) is Some(request) else {
    return None
  }
  Some({
    submission_id: id,
    text: @protocol.encode_question_response(
      answer.id,
      request.questions,
      answer.answers,
    ),
  })
}

///|
/// Accepted answers whose corresponding user input has not reached the log.
pub fn SessionQuestions::undelivered(
  self : SessionQuestions,
) -> Array[(@protocol.UserQuestionAnswer, @protocol.QuestionInput)] {
  self.answers
  .values()
  .filter_map(answer => self.input(answer.id).map(input => (answer, input)))
  .collect()
}
