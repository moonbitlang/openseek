///|
struct Service {
  pending : Map[String, @protocol.PendingUserQuestion]
  answered : Map[String, @protocol.UserQuestionAnswer]
  mut inputs : Array[(String, String, String)]
  mut generation : Int32
  changed : @cond_var.Cond
}

///|
pub fn Service::Service() -> Service {
  { pending: {}, answered: {}, inputs: [], generation: 0, changed: Cond(), }
}

///|
pub suberror QuestionError {
  QuestionError(String)
}

///|
pub impl Show for QuestionError with fn output(self, logger) {
  let QuestionError(message) = self
  logger.write_string(message)
}

///|
pub fn Service::request(
  self : Service,
  session : String,
  payload : @protocol.AskUserPayload,
) -> String raise {
  // Validate typed callers as well as the MCP JSON boundary.
  let payload : @protocol.AskUserPayload = @json.from_json(payload.to_json())
  guard !session.is_blank() else {
    raise QuestionError("a conversation is required")
  }
  let id = "question-\{@uuid.mint()}"
  self.pending[id] = { id, session, questions: payload.questions, }
  self.generation += 1
  id
}

///|
/// Expired questions produce no input. Accepted answers retain their receipts.
pub fn Service::expire(self : Service, session : String?) -> Bool {
  let before = self.pending.length()
  self.pending.retain((_, request) => {
    session is Some(owner) && request.session != owner
  })
  if before == self.pending.length() {
    return false
  }
  self.generation += 1
  true
}

///|
pub fn Service::snapshot(self : Service) -> @protocol.UserQuestionSnapshot {
  { generation: self.generation, requests: self.pending.values().to_array(), }
}

///|
/// The first answer wins across clients. Identical retries recover success;
/// a different answer to an already resolved request is a stale submission.
pub fn Service::answer(
  self : Service,
  answer : @protocol.UserQuestionAnswer,
) -> Unit raise QuestionError {
  if self.answered.get(answer.id) is Some(previous) &&
    previous.session == answer.session {
    guard previous == answer else {
      raise QuestionError("question was already answered")
    }
    return
  }
  guard self.pending.get(answer.id) is Some(request) &&
    request.session == answer.session else {
    raise QuestionError("question request no longer exists")
  }
  if answer.answers is Some(answers) {
    guard answers.length() == request.questions.length() &&
      request.questions.all(question => {
        answers.get(question.id).map_or(false, text => !text.is_blank())
      }) else {
      raise QuestionError("answer every question, or skip the request")
    }
  }
  self.answered[answer.id] = {
    ..answer,
    answers: answer.answers.map(values => values.copy()),
  }
  self.pending.remove(answer.id)
  self.generation += 1
  let response = @message_context.UserQuestionResponse(
    request_id=answer.id,
    questions=request.questions,
    answers=answer.answers,
  )
  self.inputs.push((answer.session, response.encode(), answer.id + "-result"))
  self.changed.broadcast()
}

///|
/// Use the existing session-input delivery path for user answers.
/// Include the original questions so answers remain interpretable after the
/// agent has continued work. The shared XML envelope also gives the transcript
/// a readable presentation without exposing the transport payload.
pub async fn Service::run(
  self : Service,
  deliver : async (String, String, String) -> Unit,
  report_error : (String, String) -> Unit,
) -> Unit {
  @async.with_task_group(group => {
    while true {
      for (session, text, id) in self.take_inputs() {
        group.spawn_bg(() => {
          deliver(session, text, id) catch {
            error =>
              report_error(
                session,
                "Could not deliver question answer \{id}: \{error}",
              )
          }
        })
      }
      self.changed.wait()
    }
  })
}

///|
pub extend QuestionError with Show::{output, to_string}

///|
pub fn Service::take_inputs(self : Service) -> Array[(String, String, String)] {
  let inputs = self.inputs
  self.inputs = []
  inputs
}
