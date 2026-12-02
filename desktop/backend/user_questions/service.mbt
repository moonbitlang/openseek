///|
#derive(Eq)
priv enum Outcome {
  Pending
  Answered(Map[String, String])
  Skipped
}

///|
priv struct Request {
  run_id : String?
  pending : @protocol.PendingUserQuestion
  mut outcome : Outcome
}

///|
struct Service {
  entries : Array[Request]
  mut inputs : Array[(String, String, String)]
  mut generation : Int32
  changed : @cond_var.Cond
}

///|
pub fn Service::Service() -> Service {
  { entries: [], inputs: [], generation: 0, changed: Cond(), }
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
  run_id? : String,
) -> String raise {
  // Validate typed callers as well as the MCP JSON boundary.
  let payload : @protocol.AskUserPayload = @json.from_json(payload.to_json())
  guard !session.is_blank() else {
    raise QuestionError("a conversation is required")
  }
  let entry : Request = {
    pending: {
      id: "question-\{@uuid.mint()}",
      session,
      questions: payload.questions,
    },
    run_id,
    outcome: Pending,
  }
  self.entries.push(entry)
  self.generation += 1
  entry.pending.id
}

///|
/// Retire unanswered requests owned by this run. Already accepted inputs
/// retain their delivery and retry receipts.
pub fn Service::expire_run(self : Service, run_id : String) -> Bool {
  let before = self.entries.length()
  self.entries.retain(entry => {
    !(entry.run_id == Some(run_id) && entry.outcome is Pending)
  })
  if self.entries.length() == before {
    return false
  }
  self.generation += 1
  true
}

///|
pub fn Service::snapshot(self : Service) -> @protocol.UserQuestionSnapshot {
  {
    generation: self.generation,
    requests: self.entries.filter_map(entry => {
      if entry.outcome is Pending {
        Some(entry.pending)
      } else {
        None
      }
    }),
  }
}

///|
/// The first answer wins across clients. Identical retries recover success;
/// a different answer to an already resolved request is a stale submission.
pub fn Service::answer(
  self : Service,
  answer : @protocol.UserQuestionAnswer,
) -> Unit raise QuestionError {
  guard self.entries
    .iter()
    .find_first(entry => {
      entry.pending.id == answer.id && entry.pending.session == answer.session
    })
    is Some(entry) else {
    raise QuestionError("question request no longer exists")
  }
  let outcome = if answer.answers is Some(answers) {
    guard answers.length() == entry.pending.questions.length() &&
      entry.pending.questions.all(question => {
        answers.get(question.id).map_or(false, text => !text.is_blank())
      }) else {
      raise QuestionError("answer every question, or skip the request")
    }
    Answered(answers.copy())
  } else {
    Skipped
  }
  if !(entry.outcome is Pending) {
    guard entry.outcome == outcome else {
      raise QuestionError("question was already answered")
    }
    return
  }
  entry.outcome = outcome
  self.generation += 1
  let response = @message_context.UserQuestionResponse(
    request_id=entry.pending.id,
    questions=entry.pending.questions,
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
