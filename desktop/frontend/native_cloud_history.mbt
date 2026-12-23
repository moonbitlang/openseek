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
fn history_key(account : String, session : String) -> String {
  @conversation.Id(
    source=@conversation.CloudLive,
    channel=account,
    conversation=session,
  ).key()
}

///|
fn history_labels(locale : @i18n.Locale) -> Json {
  let labels = @conversation.menu_labels(locale)
  let (body, archived, undo) = match locale {
    English =>
      (
        "This cannot be undone. Published shares remain.", "Chat archived", "Undo",
      )
    Spanish =>
      (
        "Esta acción no se puede deshacer. Los enlaces compartidos se conservan.",
        "Chat archivado", "Deshacer",
      )
    SimplifiedChinese =>
      (
        "此操作无法撤销。已发布的分享会保留。", "对话已归档",
        "撤销",
      )
    TraditionalChinese =>
      (
        "此操作無法復原。已發布的分享會保留。", "對話已歸檔",
        "復原",
      )
    Japanese =>
      (
        "この操作は取り消せません。公開済みの共有は残ります。",
        "チャットをアーカイブしました", "元に戻す",
      )
  }
  labels["cancel"] = Json::string(shell_text(locale, CancelLabel))
  labels["save"] = Json::string(@settings.text(locale, SaveModel))
  labels["deleteTitle"] = Json::string(shell_text(locale, DeleteChatQuestion))
  labels["deleteBody"] = Json::string(body)
  labels["archived"] = Json::string(archived)
  labels["undo"] = Json::string(undo)
  Json::object(labels)
}

///|
#derive(Eq)
priv struct NativeCloudChat {
  id : @mobile_shell.CloudChatId
  title : String
  location : @workspace_types.Location?
  current : Bool
  pinned : Bool
  editable : Bool
  removable : Bool
  project_id : String?
  project_name : String?
  independent : Bool
}

///|
impl ToJson for NativeCloudChat with fn to_json(self) {
  let fields : Map[String, Json] = {
    "id": ToJson::to_json(self.id),
    "title": Json::string(self.title),
    "current": Json::boolean(self.current),
    "pinned": Json::boolean(self.pinned),
    "editable": Json::boolean(self.editable),
    "removable": Json::boolean(self.removable),
    "projectId": self.project_id.map_or(Json::null(), Json::string),
    "projectName": self.project_name.map_or(Json::null(), Json::string),
    "independent": Json(self.independent),
  }
  if self.location is Some(Worktree(_, _)) {
    fields["displayTitle"] = Json(with_worktree_name(self.title, self.location))
  }
  Json::object(fields)
}

///|
/// Compare only the conversation activity that affects menu availability;
/// streaming text must not trigger a sort or a new history snapshot.
priv struct NativeCloudHistoryInput {
  identity : String?
  account_epoch : Int32
  account : String?
  cloud : @cloud.State
  busy : Set[String]
  pins : Array[String]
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
    cloud: self.cloud,
    pins: self.pinned_conversations,
    busy: Set::from_array(
      [
        for id, chat in self.cloud.conversations if chat.sending ||
        chat.generating ||
        chat.outgoing is Some(_) => id
      ],
    ),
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
  physical_equal(self.pins, other.pins) &&
  physical_equal(self.cloud.sessions, other.cloud.sessions) &&
  self.cloud.projects == other.cloud.projects &&
  physical_equal(self.cloud.cached_sessions, other.cloud.cached_sessions) &&
  physical_equal(self.cloud.metadata_saves, other.cloud.metadata_saves) &&
  physical_equal(self.cloud.deletions, other.cloud.deletions) &&
  self.busy == other.busy
}

///|
fn NativeCloudHistoryInput::chats(
  self : NativeCloudHistoryInput,
) -> Array[NativeCloudChat] {
  guard self.account is Some(account) else { return [] }
  let pins = Set::from_array(self.pins)
  ordered_by_recency(
    [
      for session in self.cloud.sidebar_sessions() if !session.archived => {
        let project = session.project_id()
        let chat : NativeCloudChat = {
          id: { account, session: session.id, },
          location: session.known_location(),
          title: cloud_chat_title(
            session,
            self.locale,
            grouped=project is Some(_),
          ),
          pinned: pins.contains(history_key(account, session.id)),
          editable: !self.cloud.sessions.is_empty() &&
          !self.cloud.metadata_saves.contains(session.id) &&
          !self.cloud.deletions.contains(session.id),
          removable: !session.generating && !self.busy.contains(session.id),
          current: self.current ==
          Some(@interop.Cloud(account~, session=session.id)),
          project_id: project.map(id => id.0),
          project_name: project.bind(id => self.cloud.project_name(id)),
          independent: session.location is Known(Standalone) &&
          session.github_resource is None,
        }
        (cloud_chat_stamp(session), chat)
      }
    ],
  )
}

///|
priv suberror NativeCloudHistory {
  NativeCloudHistory(NativeCloudHistoryInput)
}

///|
fn native_cloud_history_subscription(
  model : Model,
  emit : @cmd.Emit[Msg],
) -> @sub.Sub {
  @crash_page.until_crash(
    "native-cloud-history",
    NativeCloudHistory(model.native_cloud_history_input()),
    (payload, scheduler) => {
      guard payload is NativeCloudHistory(initial) else { return None }
      let mut input = initial
      let mut rows = input.chats()
      let mut undo : @mobile_shell.CloudChatId? = None
      let mut expiry = None
      fn publish_history(account : String?) {
        if @mobile_shell.owns(CloudHistory) {
          @mobile_shell.state(CloudHistory, {
            "account": account.map_or(Json::null(), Json::string),
            "chats": ToJson::to_json(rows),
            "labels": history_labels(input.locale),
            "undo": ToJson::to_json(undo),
          })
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
      let close = @mobile_shell.cloud_history.bind((command, finish) => {
        let { account, session, action, } = command
        let id : @mobile_shell.CloudChatId = { account, session, }
        let epoch = input.account_epoch
        let message : Msg = match action {
          Open => OpenCloudConversation(account~, session~)
          Pin(value) =>
            ConversationPinToggled(history_key(account, session), value)
          Rename(title) =>
            CloudAction(@cloud.Edit(account~, session~, edit=Rename(title)))
          Archive(value) =>
            CloudAction(@cloud.Edit(account~, session~, edit=Archive(value)))
          Delete => CloudAction(@cloud.Delete(session))
        }
        scheduler.add(
          emit(
            MobileAction(
              model => {
                guard @mobile_shell.allows(CloudHistory) &&
                  model.account_epoch == epoch &&
                  model.cloud_account() == Some(account) &&
                  model.console.auth is AuthSignedIn(..) else {
                  return false
                }
                match action {
                  Archive(false) =>
                    undo == Some(id) &&
                    model.cloud.can_edit(session, Archive(false))
                  Open => model.can_open_native_history(account, session)
                  Pin(_) =>
                    model.can_open_native_history(account, session) &&
                    rows.any(row => row.id == id && row.editable)
                  Rename(title) => model.cloud.can_edit(session, Rename(title))
                  Archive(true) => model.cloud.can_edit(session, Archive(true))
                  Delete =>
                    model.can_open_native_history(account, session) &&
                    model.cloud.can_delete(session)
                }
              },
              message,
              finish,
            ),
          ),
        )
        true
      })
      present()
      Some({
        unload: _ => {
          rows = []
          undo = None
          if expiry is Some(timer) {
            @dom.window().clear_timeout(timer)
          }
          close()
          @mobile_shell.state(Account, Json::null())
          publish_history(None)
        },
        update_tagger: next => {
          if next is NativeCloudHistory(updated) && !updated.same_source(input) {
            let owner_changed = updated.identity != input.identity ||
              updated.account_epoch != input.account_epoch ||
              updated.account != input.account
            let previous = undo
            if owner_changed {
              undo = None
            } else if updated.account is Some(account) {
              if undo is Some(id) &&
                !updated.cloud.can_edit(id.session, Archive(false)) {
                undo = None
              }
              for session, save in input.cloud.metadata_saves {
                if save.edit is Archive(true) &&
                  updated.cloud.can_edit(session, Archive(false)) {
                  undo = Some({ account, session, })
                }
              }
            }
            if previous != undo {
              if expiry is Some(timer) {
                @dom.window().clear_timeout(timer)
              }
              expiry = if undo is Some(_) {
                Some(
                  @dom.window().set_timeout(
                    () => {
                      undo = None
                      expiry = None
                      publish_history(input.account)
                    },
                    5000,
                  ),
                )
              } else {
                None
              }
            }
            let locale_changed = updated.locale != input.locale
            input = updated
            let chats = input.chats()
            if owner_changed ||
              locale_changed ||
              previous != undo ||
              chats != rows {
              rows = chats
              present()
            }
          }
        },
      })
    },
  )
}
