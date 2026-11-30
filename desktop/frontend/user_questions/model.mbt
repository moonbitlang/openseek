///|
#derive(Debug, Eq)
priv struct Card {
  request : @protocol.PendingUserQuestion
  draft : @question_card.Model
}

///|
#derive(Debug, Eq)
struct Model {
  generation : Int32?
  cards : Array[Card]
}

///|
pub fn Model::Model() -> Model {
  { generation: None, cards: [], }
}

///|
#derive(Debug, Eq)
pub(all) enum Msg {
  Snapshot(@protocol.UserQuestionSnapshot)
  Interact(request~ : String, @question_card.Action)
  Failed(request~ : String, error~ : String)
}

///|
/// Retain draft text across reconnect, but let the new host reset its revision.
pub fn Model::reconnecting(self : Model) -> Model {
  {
    generation: None,
    cards: self.cards.map(card => { ..card, draft: card.draft.reconnecting(), }),
  }
}

///|
pub fn Model::apply_snapshot(
  self : Model,
  snapshot : @protocol.UserQuestionSnapshot,
) -> Model {
  {
    generation: Some(snapshot.generation),
    cards: snapshot.requests.map(request => {
      if self.cards.iter().find_first(card => card.request == request)
        is Some(card) {
        card
      } else {
        { request, draft: @question_card.Model(), }
      }
    }),
  }
}

///|
fn Model::card_for(self : Model, session : String) -> Card? {
  self.cards.iter().find_first(card => card.request.session == session)
}

///|
pub fn Model::awaits_answer(self : Model, session : String) -> Bool {
  self.card_for(session).map_or(false, card => !card.draft.is_sending())
}

///|
fn Card::questions(self : Card) -> Array[@question_card.Question] {
  self.request.questions.map(question => {
    id: question.id,
    title: question.title,
    options: question.options
    .unwrap_or([])
    .map(label => { label, description: "", }),
  })
}

///|
pub fn Model::update(
  self : Model,
  msg : Msg,
  channel : @interop.ChannelId,
  emit : @cmd.Emit[Msg],
  submit? : (@protocol.UserQuestionAnswer, @cmd.Emit[Msg]) -> @cmd.Cmd,
) -> (@cmd.Cmd, Model) {
  match msg {
    Snapshot(snapshot) => {
      if self.generation is Some(generation) && snapshot.generation < generation {
        return (@cmd.none, self)
      }
      (@cmd.none, self.apply_snapshot(snapshot))
    }
    Interact(request~, Submit(skip~)) => {
      guard self.cards.iter().find_first(card => card.request.id == request)
        is Some(card) &&
        card.draft.can_submit(card.questions(), skip~) else {
        return (@cmd.none, self)
      }
      let answers = if skip { None } else { Some(card.draft.answers()) }
      let payload : @protocol.UserQuestionAnswer = {
        id: request,
        session: card.request.session,
        answers,
      }
      (
        match submit {
          Some(submit) => submit(payload, emit)
          None => answer(channel, payload, emit)
        },
        {
          ..self,
          cards: self.cards.map(card => {
            if card.request.id == request {
              {
                ..card,
                draft: card.draft.update(card.questions(), Submit(skip~)),
              }
            } else {
              card
            }
          }),
        },
      )
    }
    Interact(request~, action) =>
      (
        @cmd.none,
        {
          ..self,
          cards: self.cards.map(card => {
            if card.request.id == request && !card.draft.is_sending() {
              { ..card, draft: card.draft.update(card.questions(), action), }
            } else {
              card
            }
          }),
        },
      )
    Failed(request~, error~) =>
      (
        @cmd.none,
        {
          ..self,
          cards: self.cards.map(card => {
            if card.request.id == request {
              { ..card, draft: card.draft.failed(error), }
            } else {
              card
            }
          }),
        },
      )
  }
}

///|
pub extend Model with Debug::{to_repr}

///|
pub extend Model with Eq::{equal, not_equal}

///|
pub extend Msg with Debug::{to_repr}

///|
pub extend Msg with Eq::{equal, not_equal}
