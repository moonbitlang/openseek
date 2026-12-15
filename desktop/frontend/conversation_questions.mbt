///|
#derive(Eq)
priv enum QuestionOwner {
  Host(@interop.ChannelId, Int32)
  CloudTask(String, String, String)
}

///|
#derive(Eq)
priv struct ConversationQuestion {
  owner : QuestionOwner
  card : @user_questions.Card
  connected : Bool
  locale : @i18n.Locale
}

///|
fn Model::conversation_question(
  self : Model,
  column : ChatColumn,
) -> ConversationQuestion? {
  match column {
    CloudTranscript(..) => {
      guard self.cloud_identity() is Some(@interop.Cloud(account~, session~)) &&
        self.cloud.conversations.get(session) is Some(conversation) &&
        conversation.control
        is Some({ status: Running, active_task_id: Some(task), .. }) &&
        conversation.questions.card_for(session) is Some(card) else {
        return None
      }
      Some({
        owner: CloudTask(account, session, task),
        card,
        connected: true,
        locale: self.locale,
      })
    }
    Transcript(conversation=conv, ..) => {
      guard !conv.is_archived_read_only() &&
        self.device_state(conv.device) is Some(device) &&
        device.questions.card_for(conv.session_id) is Some(card) else {
        return None
      }
      Some({
        owner: Host(conv.device, device.connection_generation),
        card,
        connected: device.bridge is Connected,
        locale: self.locale,
      })
    }
    _ => None
  }
}

///|
fn ConversationQuestion::message(
  self : ConversationQuestion,
  msg : @user_questions.Msg,
) -> Msg {
  match self.owner {
    CloudTask(account, session, task) =>
      CloudQuestions(account~, session~, task~, msg)
    Host(channel, connection_generation) =>
      UserQuestions(channel~, connection_generation~, msg)
  }
}

///|
fn Model::question_region(
  self : Model,
  column : ChatColumn,
  dispatch : @cmd.Emit[Msg],
) -> @html.Html {
  if @mobile_shell.owns(Questions) {
    return @html.nothing
  }
  let children = if self.conversation_question(column) is Some(question) {
    [
      question.card.view(
        question.locale,
        question.connected,
        dispatch.map(msg => question.message(msg)),
      ),
    ]
  } else {
    []
  }
  @html.div(class="user-question-region", children)
}
