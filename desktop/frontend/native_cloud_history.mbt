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
/// WebKit accepts a structured array. Android's WebMessageListener accepts JSON text.
extern "js" fn native_cloud_history_publisher() -> @js.Nullable[
  (String) -> Unit,
] =
  #|() => {
  #|  if (window !== window.top || location.origin !== "https://moonbit365.com") return null;
  #|  const ios = window.webkit?.messageHandlers?.consoleCloudHistoryV1;
  #|  if (typeof ios?.postMessage === "function") return json => ios.postMessage(JSON.parse(json));
  #|  const android = window.openseekAndroidCloudHistoryV1;
  #|  if (typeof android?.postMessage === "function") return json => android.postMessage(json);
  #|  return null;
  #|}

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
  @sub.custom_sub(
    "native-cloud-history",
    Local,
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
        unload: _ => close(),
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
