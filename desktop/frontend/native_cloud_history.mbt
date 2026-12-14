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
priv struct NativeCloudChat {
  id : @mobile_shell.CloudChatId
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
fn Model::native_cloud_history_input(self : Model) -> NativeCloudHistoryInput {
  let signed_in = self.console.auth is AuthSignedIn(..)
  {
    account_epoch: self.account_epoch,
    identity: if signed_in {
      self.account.map(account => account.user.user_id)
    } else {
      None
    },
    account: if signed_in {
      self.cloud_account()
    } else {
      None
    },
    sessions: self.cloud.sidebar_sessions(),
    current: if self.screen is Chat {
      self.cloud_identity()
    } else {
      None
    },
    locale: self.locale,
  }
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
  legacy : ((Json) -> Unit)?,
) -> @sub.Sub {
  @crash_page.until_crash(
    "native-cloud-history",
    NativeCloudHistory(model.native_cloud_history_input()),
    (payload, scheduler) => {
      guard payload is NativeCloudHistory(initial) else { return None }
      let mut input = initial
      let mut rows = input.chats()
      fn publish_history(account : String?) {
        if @mobile_shell.owns(CloudHistory) {
          @mobile_shell.state(CloudHistory, {
            "account": account.map_or(Json::null(), Json::string),
            "chats": ToJson::to_json(rows),
          })
        } else if legacy is Some(publish) {
          publish(ToJson::to_json(rows))
        }
      }
      fn present() {
        @mobile_shell.state(
          Account,
          input.identity.map_or(Json::null(), id => {
            "id": id,
            "scope": input.account_epoch.to_string(),
          }),
        )
        publish_history(input.account)
      }
      let close = if @mobile_shell.owns(CloudHistory) {
        @mobile_shell.cloud_history.bind((id, finish) => {
          guard rows.any(row => row.id == id) else { return false }
          let { account, session, } = id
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
          publish_history(None)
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
