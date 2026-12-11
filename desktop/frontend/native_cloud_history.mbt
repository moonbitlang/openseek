///|
#derive(Eq)
priv struct NativeCloudChatID {
  account : String
  session : String
}

///|
impl ToJson for NativeCloudChatID with fn to_json(self) {
  { "account": self.account, "session": self.session }
}

///|
#derive(Eq)
priv struct NativeCloudChat {
  id : NativeCloudChatID
  title : String
  current : Bool
}

///|
impl ToJson for NativeCloudChat with fn to_json(self) {
  {
    "id": ToJson::to_json(self.id),
    "title": self.title,
    "current": self.current,
  }
}

///|
/// Only changes to the catalog, selection, or language can affect the native
/// list. In particular, streaming transcript updates need no sort or message.
priv struct NativeCloudHistoryInput {
  account : String?
  sessions : Array[@cloud.Session]
  current : @interop.ConversationIdentity?
  locale : @i18n.Locale
}

///|
fn NativeCloudHistoryInput::same_source(
  self : NativeCloudHistoryInput,
  other : NativeCloudHistoryInput,
) -> Bool {
  self.account == other.account &&
  self.current == other.current &&
  self.locale == other.locale &&
  physical_equal(self.sessions, other.sessions)
}

///|
fn NativeCloudHistoryInput::chats(
  self : NativeCloudHistoryInput,
) -> Array[NativeCloudChat] {
  guard self.account is Some(account) else { return [] }
  ordered_by_recency(
    [
      for session in self.sessions if !session.archived => {
        let chat : NativeCloudChat = {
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
extern "js" fn native_cloud_history_listen(
  open_chat : (String, String) -> Bool,
) -> () -> Unit =
  #|openChat => {
  #|  window.consoleCloudHistoryV1 = { open: openChat };
  #|  return () => { delete window.consoleCloudHistoryV1; };
  #|}

///|
priv suberror NativeCloudHistory {
  NativeCloudHistory(NativeCloudHistoryInput)
}

///|
fn native_cloud_history_subscription(
  model : Model,
  emit : @cmd.Emit[Msg],
  publish : (String) -> Unit,
) -> @sub.Sub {
  @crash_page.until_crash(
    "native-cloud-history",
    NativeCloudHistory({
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
      guard payload is NativeCloudHistory(initial) else { return None }
      let mut input = initial
      let mut rows = input.chats()
      let close = native_cloud_history_listen((account, session) => {
        for row in rows {
          if row.id.account == account && row.id.session == session {
            scheduler.add(emit(OpenCloudConversation(account~, session~)))
            return true
          }
        }
        false
      })
      publish(ToJson::to_json(rows).stringify())
      Some({
        unload: _ => {
          rows = []
          close()
          publish("[]")
        },
        update_tagger: next => {
          if next is NativeCloudHistory(updated) && !updated.same_source(input) {
            input = updated
            let chats = input.chats()
            if chats != rows {
              rows = chats
              publish(ToJson::to_json(rows).stringify())
            }
          }
        },
      })
    },
  )
}
