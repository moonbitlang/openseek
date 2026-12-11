///|
fn Model::can_open_native_history(
  self : Model,
  account : String,
  session : String,
) -> Bool {
  self.console.auth is AuthSignedIn(..) &&
  self.cloud_account() == Some(account) &&
  !self.cloud.retired.contains(session) &&
  self.cloud.sidebar_sessions().any(row => row.id == session && !row.archived)
}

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
  identity : String?
  account_epoch : Int32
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
  self.identity == other.identity &&
  self.account_epoch == other.account_epoch &&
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
  legacy : ((String) -> Unit)?,
) -> @sub.Sub {
  @crash_page.until_crash(
    "native-cloud-history",
    NativeCloudHistory({
      account_epoch: model.account_epoch,
      identity: if model.console.auth is AuthSignedIn(..) {
        model.account.map(account => account.user.user_id)
      } else {
        None
      },
      account: if model.console.auth is AuthSignedIn(..) {
        model.cloud_account()
      } else {
        None
      },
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
      fn present() {
        @mobile_shell.state(
          Account,
          input.identity.map_or(Json::null(), id => {
            "id": id,
            "scope": input.account_epoch.to_string(),
          }),
        )
        @mobile_shell.state(CloudHistory, {
          "account": input.account.map_or(Json::null(), Json::string),
          "chats": ToJson::to_json(rows),
        })
        if legacy is Some(publish) {
          publish(ToJson::to_json(rows).stringify())
        }
      }
      let close = if @mobile_shell.owns(CloudHistory) {
        @mobile_shell.bind(CloudHistory, (cmd, finish) => {
          guard cmd.action == "open" &&
            cmd.data
            is { "account": String(account), "session": String(session), .. } &&
            rows.any(row => {
              row.id.account == account && row.id.session == session
            }) else {
            return false
          }
          scheduler.add(
            emit(
              MobileAction(
                model => {
                  @mobile_shell.allows(CloudHistory) &&
                  model.can_open_native_history(account, session)
                },
                OpenCloudConversation(account~, session~),
                finish,
              ),
            ),
          )
          true
        })
      } else if legacy is Some(_) {
        native_cloud_history_listen((account, session) => {
          for row in rows {
            if row.id.account == account && row.id.session == session {
              scheduler.add(emit(OpenCloudConversation(account~, session~)))
              return true
            }
          }
          false
        })
      } else {
        () => ()
      }
      present()
      Some({
        unload: _ => {
          rows = []
          close()
          @mobile_shell.state(Account, Json::null())
          @mobile_shell.state(CloudHistory, {
            "account": Json::null(),
            "chats": [],
          })
          if legacy is Some(publish) {
            publish("[]")
          }
        },
        update_tagger: next => {
          if next is NativeCloudHistory(updated) && !updated.same_source(input) {
            let owner_changed = updated.identity != input.identity ||
              updated.account_epoch != input.account_epoch ||
              updated.account != input.account
            input = updated
            let chats = input.chats()
            if owner_changed || chats != rows {
              rows = chats
              present()
            }
          }
        },
      })
    },
  )
}
