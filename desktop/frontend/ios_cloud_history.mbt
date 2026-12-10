///|
#derive(Eq, ToJson)
priv struct IOSCloudChatID {
  account : String
  session : String
}

///|
#derive(Eq, ToJson)
priv struct IOSCloudChat {
  id : IOSCloudChatID
  title : String
  current : Bool
}

///|
/// Only changes to the catalog, selection, or language can affect the native
/// list. In particular, streaming transcript updates need no sort or message.
priv struct IOSCloudHistoryInput {
  account : String?
  sessions : Array[@cloud.Session]
  current : @interop.ConversationIdentity?
  locale : @i18n.Locale
}

///|
fn IOSCloudHistoryInput::same_source(
  self : IOSCloudHistoryInput,
  other : IOSCloudHistoryInput,
) -> Bool {
  self.account == other.account &&
  self.current == other.current &&
  self.locale == other.locale &&
  physical_equal(self.sessions, other.sessions)
}

///|
fn IOSCloudHistoryInput::chats(
  self : IOSCloudHistoryInput,
) -> Array[IOSCloudChat] {
  guard self.account is Some(account) else { return [] }
  ordered_by_recency(
    [
      for session in self.sessions if !session.archived => {
        let chat : IOSCloudChat = {
          id: { account, session: session.id, },
          title: cloud_chat_title(session, self.locale),
          current: self.current ==
          Some(@interop.Cloud(account~, session=session.id)),
        }
        (cloud_chat_stamp(session), chat)
      }
    ],
  )
}

///|
extern "js" fn ios_cloud_history_available() -> Bool =
  #|() => window === window.top &&
  #|  location.origin === "https://moonbit365.com" &&
  #|  typeof window.webkit?.messageHandlers?.consoleCloudHistoryV1?.postMessage === "function"

///|
extern "js" fn ios_cloud_history_publish(json : String) -> Unit =
  #|json => window.webkit.messageHandlers.consoleCloudHistoryV1.postMessage(JSON.parse(json))

///|
extern "js" fn ios_cloud_history_listen(
  open_chat : (String, String) -> Bool,
) -> () -> Unit =
  #|openChat => {
  #|  window.consoleCloudHistoryV1 = { open: openChat };
  #|  return () => { delete window.consoleCloudHistoryV1; };
  #|}

///|
priv suberror IOSCloudHistory {
  IOSCloudHistory(IOSCloudHistoryInput)
}

///|
fn ios_cloud_history_subscription(
  model : Model,
  emit : @cmd.Emit[Msg],
) -> @sub.Sub {
  @sub.custom_sub(
    "ios-cloud-history",
    Local,
    IOSCloudHistory({
      account: model.cloud_account(),
      sessions: model.cloud.sidebar_sessions(),
      current: if model.screen is Chat {
        model.cloud_identity()
      } else {
        None
      },
      locale: model.locale,
    }),
    (payload, scheduler) => {
      guard payload is IOSCloudHistory(initial) else { return None }
      let mut input = initial
      let mut rows = input.chats()
      let close = ios_cloud_history_listen((account, session) => {
        for row in rows {
          if row.id.account == account && row.id.session == session {
            scheduler.add(emit(OpenCloudConversation(account~, session~)))
            return true
          }
        }
        false
      })
      ios_cloud_history_publish(ToJson::to_json(rows).stringify())
      Some({
        unload: _ => close(),
        update_tagger: next => {
          if next is IOSCloudHistory(updated) && !updated.same_source(input) {
            input = updated
            let chats = input.chats()
            if chats != rows {
              rows = chats
              ios_cloud_history_publish(ToJson::to_json(rows).stringify())
            }
          }
        },
      })
    },
  )
}
